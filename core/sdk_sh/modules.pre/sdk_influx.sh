# CUBE SDK

# PROG must be set before sourcing this file
if [ -z "$PROG" ] ; then
    echo "Error: PROG not set" >&2
    exit 1
fi

_influx()
{
    local db=$1
    shift
    local flag="-database $db"

    if echo "$@" | grep -q -i insert ; then
        for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
            timeout $SRVSTO /usr/bin/influx $flag -host $node -execute "$@" >/dev/null 2>&1 &
        done
    else
        if [ "x$FORMAT" = "xjson" ] ; then
            flag+=" -format json -pretty"
        fi
        if [ "x$VERBOSE" = "x1" ] ; then
            flag+=" -precision rfc3339"
        fi

        if ! $INFLUX $flag -execute "$@" 2>/dev/null ; then
            for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
                ! timeout $SRVTO /usr/bin/influx $flag -host $node -execute "$@" 2>/dev/null || break
            done
        fi
    fi
}

# The event ingest (#674). Until InfluxDB goes, every event is written twice: to InfluxDB as before, and to
# cube-cos-api's ingest, which stores it in MongoDB. The post runs in the background, so a hex_sdk call never
# waits on it. A line the ingest could not take, because cube-cos-api was unreachable or MongoDB had no primary
# (5xx), waits in a spool and goes after the next line that gets through. Each line carries the time of the
# call, so a spooled line keeps it. A line the ingest refuses (4xx) is dropped: sending it again changes nothing.
EVENT_INGEST_CURL=/etc/cube/api/ingest.curl
EVENT_SPOOL_DIR=/var/spool/hex_sdk
EVENT_SPOOL=$EVENT_SPOOL_DIR/events.lp
# bytes; once the spool holds this much, new lines are dropped and the oldest kept
EVENT_SPOOL_MAX=$((8 * 1024 * 1024))
# lines a flush posts at once, well under the ingest's 8 MiB a request
EVENT_SPOOL_CHUNK=1000

# POST the line protocol on stdin to the ingest; prints the HTTP status, 000 when it was not reached
_event_ingest_send()
{
    source hex_tuning /etc/settings.txt cubesys.controller
    curl -s -o /dev/null -w '%{http_code}' --connect-timeout 2 -m 10 -K $EVENT_INGEST_CURL \
        -H "Content-Type: text/plain" --data-binary @- \
        "http://$(shared_ip):8082/api/v1/datacenters/${T_cubesys_controller:-$HOSTNAME}/events?precision=u" 2>/dev/null
}

# Append the lines on stdin to the spool while it holds less than EVENT_SPOOL_MAX bytes
_event_spool()
{
    mkdir -p -m 0700 $EVENT_SPOOL_DIR 2>/dev/null || return 0
    (
        flock -w 10 9 || exit 0
        [ $(stat -c %s $EVENT_SPOOL 2>/dev/null || echo 0) -lt $EVENT_SPOOL_MAX ] || exit 0
        cat >>$EVENT_SPOOL
    ) 9>>$EVENT_SPOOL.lock
}

# Post the spool, EVENT_SPOOL_CHUNK lines at a time, one flush at a time. The spool is moved aside first, so
# lines spooled meanwhile start a new one. What a flush could not post stays aside for the next flush.
_event_spool_flush()
{
    local sending=$EVENT_SPOOL.sending
    [ -s $EVENT_SPOOL -o -s $sending ] || return 0
    (
        flock -n 8 || exit 0
        if [ ! -s $sending ] ; then
            ( flock -w 10 9 && mv -f $EVENT_SPOOL $sending ) 9>>$EVENT_SPOOL.lock || exit 0
        fi
        while [ -s $sending ] ; do
            case $(head -n $EVENT_SPOOL_CHUNK $sending | _event_ingest_send) in
                2??|4??) sed -i "1,${EVENT_SPOOL_CHUNK}d" $sending ;;
                *) exit 0 ;;
            esac
        done
        rm -f $sending
    ) 8>>$EVENT_SPOOL.flush
}

# $1 is a line of line protocol without a timestamp. A caller that cannot read the credential (hex_cli runs
# some commands as admin) skips the ingest; before config_api first writes the credential, root spools.
_event_ingest()
{
    [ ! -e $EVENT_INGEST_CURL -o -r $EVENT_INGEST_CURL ] || return 0
    local line="$1 ${EPOCHREALTIME//[!0-9]/}"
    (
        local code=000
        [ ! -r $EVENT_INGEST_CURL ] || code=$(_event_ingest_send <<<"$line")
        case $code in
            2??) _event_spool_flush ;;
            4??) ;;
            *) _event_spool <<<"$line" ;;
        esac
    ) </dev/null >/dev/null 2>&1 &
}

influx_event()
{
    local rc=0
    _influx events "$@" 2>/dev/null 2>&1 || rc=$?
    if [[ "$1" =~ ^[Ii][Nn][Ss][Ee][Rr][Tt][[:space:]]+(.+)$ ]] ; then
        _event_ingest "${BASH_REMATCH[1]}"
    fi
    return $rc
}

# The newest $2 events of class $1 (audit, health or system), newest first, as the JSON array cube-cos-api gives
# the cluster's nodes. $3, as component=vip, narrows them. It asks at the VIP first, then each control: the VIP
# check reads its own last results while the VIP is moving.
_event_records()
{
    local addr="" records=""
    source hex_tuning /etc/settings.txt cubesys.controller
    for addr in $(shared_ip) $(echo "$CUBE_NODE_CONTROL_JSON" | jq -r '.[].ip.management') ; do
        if records=$(curl -sf --connect-timeout 2 -m $SRVSTO -G \
            -H "Node: $HOSTNAME" -H "Authorization: Bearer $(cat /var/run/cube-cos-api/node_token 2>/dev/null)" \
            -d "class=$1" -d "limit=$2" ${3:+--data-urlencode "$3"} \
            "http://$addr:8082/api/v1/datacenters/${T_cubesys_controller:-$HOSTNAME}/events/records" 2>/dev/null \
            | jq -ce .data) && [ -n "$records" ] ; then
            echo "$records"
            return 0
        fi
    done
    return 1
}

# Print the events on stdin the way the influx CLI printed a query: a table, or JSON with FORMAT=json; times in
# ns, or in RFC 3339 with VERBOSE=1. $1 is the class, $2 the columns, * for every one the events have. jq 1.6
# holds a number as a double, too short for ns, so sed takes the quotes off the JSON ones.
_event_print()
{
    local json=false
    [ "x$FORMAT" != "xjson" ] || json=true
    jq -r --indent 4 --arg name "$1" --arg columns "$2" --arg verbose "$VERBOSE" --argjson json $json '
        def ns: (.[0:19] + "Z" | fromdate | tostring)
            + ((.[19:] | ltrimstr(".") | rtrimstr("Z")) + "000000000")[0:9];
        def row($widths): [range(length) as $i | if $i == length - 1 then .[$i]
            else .[$i] + (" " * ($widths[$i] - (.[$i] | length)) // "") + " " end] | add;
        (if $columns == "*" then ([.[] | keys[]] | unique) - ["time"] else $columns / "," end) as $fields
        | (["time"] + $fields) as $header
        | map(. as $event
            | [if $verbose == "1" then .time elif $json then "ns:" + (.time | ns) else .time | ns end]
            + [$fields[] | $event[.]]) as $rows
        | if $json then
            {results: [if $rows == [] then {} else {series: [{name: $name, columns: $header, values: $rows}]} end]}
        elif $rows == [] then
            empty
        else
            ([$header, ($header | map("-" * length))] + ($rows | map(map(. // "" | tostring)))) as $lines
            | [range($header | length) as $i | [$lines[][$i] | length] | max] as $widths
            | "name: \($name)", ($lines[] | row($widths))
        end' | sed -E 's/^( +)"ns:([0-9]+)"/\1\2/'
}

# $1 class, $2 columns, $3 limit, $4 filter
_event_show()
{
    local records=""
    records=$(_event_records "$1" "$3" "$4") || return 1
    _event_print "$1" "$2" <<<"$records"
}

influx_event_health()
{
    local component=$1
    local limit=${2:-10}
    local tagfield="component,code,description,node,log"

    [ "x$VERBOSE" != "x1" ] || tagfield="code,component,description,detail,log,node"

    if [ "x$1" = "x" ] ; then
        for component in $($HEX_SDK toggle_health_check | cut -d":" -f1) ; do
            _event_show health "$tagfield" "$limit" "component=$component"
        done
    else
        _event_show health "$tagfield" "$limit" "component=$component"
    fi

}


influx_event_system()
{
    local re='^[0-9]+$'
    local limit=10
    local category=
    if [ $# -eq 1 ] ; then
        if [[ $1 =~ $re ]] ; then
            limit=$1
        else
            local category=$1
        fi
    elif [ $# -gt 1 ] ; then
        category=$1
        limit=$2
    fi
    local tagfield="host,node,category,service,severity,message,metadata"

    [ "x$VERBOSE" != "x1" ] || tagfield="*"

    if [ "x$category" = "x" ] ; then
        _event_show system "*" "$limit"
    else
        _event_show system "$tagfield" "$limit" "category=$category"
    fi
}

influx_event_audit()
{
    local re='^[0-9]+$'
    local limit=10
    local pcmd=
    if [ $# -eq 1 ] ; then
        if [[ $1 =~ $re ]] ; then
            limit=$1
        else
            local pcmd=$1
        fi
    elif [ $# -gt 1 ] ; then
        pcmd=$1
        limit=$2
    fi
    local tagfield="node,gcmd,pcmd,cmd"

    [ "x$VERBOSE" != "x1" ] || tagfield="node,gusr,gcmd,gpid,pusr,pcmd,ppid,usr,cmd,pid"

    if [ "x$pcmd" = "x" ] ; then
        _event_show audit "$tagfield" "$limit"
    else
        _event_show audit "$tagfield" "$limit" "pcmd=$pcmd"
    fi
}
