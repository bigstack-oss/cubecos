# CUBE SDK

# PROG must be set before sourcing this file
if [ -z "$PROG" ] ; then
    echo "Error: PROG not set" >&2
    exit 1
fi

source ${SDK_DIR}/modules/errcodes
source ${SDK_DIR}/modules/sdk_ovn.sh   # _ovn_metadata_* helpers used by health_neutron_check/repair
source ${SDK_DIR}/modules/sdk_advisor.sh   # ADVISOR_AGENT_UNIT_NAME used by health_advisor_check
# _check is invoked by lmi which lacks persmissions to run
# ssh commands like is_remote_running. Wrap it with /usr/sbin/hex_config sdk_run
ERR_CODE=${ERR_CODE:-0}         # health_check error code
ERR_MSG=                        # health_check error message
ERR_LOG=                        # health_check log file
ERR_LOGSIZE=100                 # health_check log size (number of lines)
DESCRIPTION=                    # health_check result description

health_errcode_dump()
{
    printf "%22s %3s %s\n" "component" "err" "description"
    for srvidx in $(echo ${!ERR_CODE[@]} | tr ' ' '\n' | sort | uniq) ; do
        srv=$(echo $srvidx | cut -d"," -f1)
        idx=$(echo $srvidx | cut -d"," -f2)
        printf "%22s %3s %s\n" "$srv" "$idx" "${ERR_CODE[$srvidx]}"
    done
}

health_errcode_lookup()
{
    local srv=${1:-NOSUCHSRV}
    local err=${2:-0}

    if [ $err -eq 0 ] ; then
        echo -n ok
    else
        echo -n ${ERR_CODE[$srv,$err]:-$err undefined}
    fi
}

# Is one OpenStack API answering through the VIP, as blackbox_exporter sees it?
#
# This is the replacement for monasca-agent's http_check plugin, whose http_status series
# the six API health checks read: 0 meant the probe got an acceptable answer and anything
# else meant it did not. probe_success states the same thing the other way round -- 1 is
# up -- and carries the service label config_prometheus.cpp puts on each target, so the
# lookup stays by name.
#
# "No such series" is deliberately NOT a failure, which is the one behaviour that changes.
# Under monasca an absent point compared as null != 0 and read as "endpoint unreachable",
# so a metric pipeline that was itself down turned all six checks NG and pointed the
# operator at six innocent services. health_prometheus_check and health_influxdb_check
# exist to report that; here the remaining conditions in each function -- the service
# lists and the systemd states -- still run and still say something true.
_health_api_reachable()
{
    local service=$1
    local result

    result=$($CURL -sf --get \
                --data-urlencode "query=probe_success{job=\"blackbox-openstack\",service=\"$service\"}" \
                http://localhost/prometheus/api/v1/query 2>/dev/null \
                | jq -r '.data.result[0].value[1] // empty' 2>/dev/null)

    [ "$result" != "0" ]
}

_health_report()
{
    local tmp=${1%_report}
    local srv=${tmp#health_}
    local chk=${tmp}_check
    $chk 2>/dev/null
    local err=$?

    if [ $err -eq 0 ] ; then
        local hth="healthy"
    else
        local hth="unhealthy"
    fi
    local des=${DESCRIPTION:-$(health_errcode_lookup $srv $err)}

    if [ "$FORMAT" = "none" ] ; then
        :
    elif [ "$FORMAT" = "json" ] ; then
        cat <<EOF
{"status" : "$hth","error_code" : "$err","description" : "$des"}
EOF
    elif [ "$FORMAT" = "shell" ] ; then
        cat <<EOF
status=$hth
error_code=$err
description="$des"
EOF
    elif [ "$FORMAT" = "line" ] ; then
        printf "status=$hth,error_code=$err,description=$des\n"
    else
        printf "+%12s+%12s+%44s+\n" | tr " " "-"
        printf "| %-10s | %10s | %42s |\n" "status" "error_code" "description"
        printf "+%12s+%12s+%44s+\n" | tr " " "-"
        printf "| %-10s | %10s | %42s |\n" $hth $err "$des"
        printf "+%12s+%12s+%44s+\n" | tr " " "-"
    fi
}

# Auto_repair gate: repair every round below maxerr, then back off to every Nth
# round instead of giving up forever. Args: <count> <maxerr> <backoff>.
_health_repair_due()
{
    local count=$1 maxerr=$2 backoff=$3
    [ "$count" -lt "$maxerr" ] || [ $(( (count - maxerr) % backoff )) -eq 0 ]
}

_health_fail_log()
{
    local srv=$(caller 0 | cut -d" " -f2 | sed -e "s/^health_//" -e "s/_check$//")

    [ "$VERBOSE" != "1" ] || echo -e "$ERR_MSG"

    local maxerr=6
    if [ -f /etc/alert.level ] ; then
        maxerr=$(cat /etc/alert.level | tr -d '\n')
    fi

    if [ -f /etc/alert.level.${srv} ] ; then
        maxerr=$(cat /etc/alert.level.${srv} | tr -d '\n')
    fi

    if [ ${_OVERRIDE_MAX_ERR:-0} -gt 0 ] ; then
        maxerr=$_OVERRIDE_MAX_ERR
    fi

    # backoff cadence past maxerr (see _health_repair_due)
    local backoff=${_HEALTH_REPAIR_BACKOFF:-10}
    # failed rounds in a row before the first repair; the rounds spent waiting
    # do not use up the maxerr budget
    local confirm=${_HEALTH_REPAIR_CONFIRM:-1}
    # minimum NG duration before the first repair
    local confirm_secs=${_HEALTH_REPAIR_CONFIRM_SECS:-0}

    local count=0
    if [ -f /tmp/health_${srv}_error.count ] ; then
        count=$(cat /tmp/health_${srv}_error.count | tr -d '\n')
    fi

    local query=
    local description="$(health_errcode_lookup $srv $ERR_CODE)"
    if [ -e $HEX_STATE_DIR/health_${srv}_check_disabled ] ; then
        description="disabled"
        ERR_CODE=0
    fi
    if [ "$ERR_CODE" == "0" ] ; then
        rm -f /tmp/health_${srv}_error.count /tmp/health_${srv}_error.since
    else
        echo "==============================" >> /var/log/health_${srv}_error.log
        echo $(date) >> /var/log/health_${srv}_error.log
        echo "error code: $ERR_CODE" >> /var/log/health_${srv}_error.log
        echo "error desc: $description" >> /var/log/health_${srv}_error.log
        echo -e "$ERR_MSG" $'\n' >> /var/log/health_${srv}_error.log
        # Only spend the maxerr auto-repair budget on failures the system could act on.
        # While the cluster is not ready the auto_repair below is skipped, so counting
        # those rounds would exhaust maxerr and, once the cluster comes ready, permanently
        # gate auto_repair off -- the count only resets on a passing check, which can't
        # happen without the repair. So increment (and attempt) only when ready.
        # likewise during a roll: nodes are deliberately down and the roll owns
        # service state; repairing fights it
        # Hidden opt-out: skip auto_repair if the agent dropped the marker. See #1225.
        if cube_cluster_ready && ! is_cluster_rolling && [ ! -f /etc/appliance/state/cube_repair_optout ] ; then
            local new_run=0
            [ -f /tmp/health_${srv}_error.count ] || new_run=1
            let "count = $count + 1"
            local now=$(date +%s) since=
            [ ! -s /tmp/health_${srv}_error.since ] || since=$(cat /tmp/health_${srv}_error.since)
            if [ "$new_run" -eq 1 ] || [ -z "$since" ] || [ "$since" -gt "$now" ] ; then
                since=$now
                echo $since > /tmp/health_${srv}_error.since
            fi
            local age=$(( now - since ))
            # not old enough: hold the count below the confirmation (only at the
            # step that would reach it, so a count disabled with 99 stays high)
            if [ "$count" -eq "$confirm" ] && [ "$age" -lt "$confirm_secs" ] ; then
                count=$(( confirm - 1 ))
            fi
            echo "failed count: $count" >> /var/log/health_${srv}_error.log
            echo $count > /tmp/health_${srv}_error.count
            if [ "$count" -lt "$confirm" ] ; then
                local wait_msg="auto repair waits for $confirm failed checks in a row"
                [ "$confirm_secs" -le 0 ] || wait_msg+=" over ${confirm_secs}s (NG for ${age}s)"
                echo "$wait_msg" >> /var/log/health_${srv}_error.log
            elif _health_repair_due "$(( count - confirm + 1 ))" "$maxerr" "$backoff" ; then
                local auto_repair_func="_health_${srv}_auto_repair"
                if Quiet type $auto_repair_func 2>/dev/null ; then
                    query="insert health,component=$srv,node=$HOSTNAME,code=$ERR_CODE description=\"fixing\""
                    $auto_repair_func &
                    echo $! > $runtime
                    influx_event "${query},detail=\"$auto_repair_func $(cat $runtime) ($count/$maxerr)\""
                    ln -sf $runtime $CLUSTER_REPAIRING
                    wait $(cat $runtime)
                    query="insert health,component=$srv,node=$HOSTNAME,code=$ERR_CODE description=\"fixing completed\""
                    influx_event "${query},detail=\"$auto_repair_func $(cat $runtime) ($count/$maxerr)\""
                    rm -f $runtime $CLUSTER_REPAIRING
                fi
            fi
        fi
    fi

    cat <<EOF >/run/health_${srv}_check
{"SERVICE" : "$srv","ERROR_CODE" : "$ERR_CODE","DESCRIPTION" : "$description"}
EOF

    local err_msg_oneline=`echo -e "$ERR_MSG" | paste -s -d';' /dev/stdin`
    local log="${srv}-${HOSTNAME}-$(date +%s)-$(mktemp -u XXXX)"
    local log_pth="log/$log"
    local log_url=
    rm -f /tmp/$log
    query="insert health,component=$srv,node=$HOSTNAME,code=$ERR_CODE description=\"$description\""
    if [ $count -lt $maxerr -a "x$ERR_LOG" != "x" -a $ERR_CODE -ne 0 ] ; then
        local keys=$(cat /run/ec2.key 2>/dev/null)
        local access=$(echo $keys | awk '{print $1}')
        local secret=$(echo $keys | awk '{print $2}')
        if [ "x$access" = "x" -o "x$secret" = "x" ] ; then
            keys="$($OPENSTACK ec2 credentials list --user admin -c Access -c Secret -f value 2>/dev/null | head -n 1)"
            access=$(echo $keys | awk '{print $1}')
            secret=$(echo $keys | awk '{print $2}')
            if [ "x$access" = "x" -o "x$secret" = "x" ] ; then
                keys=$(cat /run/ec2.key 2>/dev/null)
                if [ "x$keys" = "x" ] ; then
                    Quiet -n $OPENSTACK ec2 credentials delete admin
                    Quiet -n $OPENSTACK ec2 credentials create --user admin --project admin
                    $OPENSTACK ec2 credentials list --user admin -c Access -c Secret -f value 2>/dev/null | head -n 1 > /run/ec2.key
                    keys=$(cat /run/ec2.key 2>/dev/null)
                    keys=$keys timeout $SRVSTO $HEX_SDK os_s3_bucket_create admin log >/dev/null 2>&1
                    access=$(echo $keys | awk '{print $1}')
                    secret=$(echo $keys | awk '{print $2}')
                    Quiet -n cubectl node rsync /run/ec2.key
                fi
            else
                echo "$keys" > /run/ec2.key
                Quiet -n cubectl node rsync /run/ec2.key
            fi
        fi
        if [ "x$access" != "x" -a "x$secret" != "x" ] ; then
            cmd -v "if [ -f \"$ERR_LOG\" ] ; then tail -n $ERR_LOGSIZE $ERR_LOG ; else $ERR_LOG ; fi" > /tmp/$log
            if [ -e /tmp/${log:-NOSUCHLOG} ] ; then
                keys=$keys timeout $SRVSTO $HEX_SDK os_s3_object_put admin /tmp/$log $log_pth >/dev/null 2>&1 || cmd "rm -f /run/ec2.key"
                [ $(timeout $SRVSTO $HEX_SDK  os_s3_list admin $log_pth | wc -l) -eq 0 ] || log_url="s3://$log_pth"
                rm -f /tmp/$log
            else
                # In case collecting logs from remote fails, look for local log
                if [ -e $ERR_LOG ] ; then
                    tail -n $ERR_LOGSIZE $ERR_LOG > /tmp/$log
                    keys=$keys timeout $SRVSTO $HEX_SDK os_s3_object_put admin $ERR_LOG $log_pth >/dev/null 2>&1 || keys=$keys timeout $SRVSTO $HEX_SDK os_s3_bucket_create admin log >/dev/null 2>&1
                    log_url="s3://$log_pth"
                fi
            fi
        fi
    fi
    influx_event "${query},log=\"${log_url}\",detail=\"${err_msg_oneline}\""

    return $ERR_CODE
}

health_link_report()
{
    _health_report ${FUNCNAME[0]}
}

health_link_check()
{
    for ip in "${CUBE_NODE_LIST_IPS[@]}" ; do
        ERR_MSG+="Ping $ip ... "
        ping -c 1 -w 1 $ip >/dev/null || ERR_CODE=1
        if [ "x$ERR_CODE" = "x0" ] ; then
            ERR_MSG+="OK\n"
        else
            ERR_MSG+="FAILED\n"
            ERR_LOG=/var/log/messages
        fi
    done

    # A bnxt_en NIC's firmware command channel (HWRM) can hang while the data path
    # keeps forwarding, so the pings above pass and nothing alarms (cubecos#2257).
    # The driver logs one "Error (timeout: N)" line per request it gives up on.
    # telegraf runs this check every 10 min on control nodes only (check_service_stats),
    # hence a 10-minute window and a look at every node's kernel log.
    local window_min=10 node res count pci iface
    for node in "${CUBE_NODE_LIST_HOSTNAMES[@]}" ; do
        res=$(timeout $((SRVSTO + 5)) ssh -n root@$node \
              "logs=\$(journalctl -k -q --no-pager --since=-${window_min}min) && \
               printf '%s\n' \"\$logs\" | grep -oE 'bnxt_en [[:xdigit:]]{4}:[[:xdigit:]]{2}:[[:xdigit:]]{2}\.[0-7] .+: Error \(timeout: ' | \
               sed 's/^bnxt_en //; s/: Error (timeout: $//' | sort | uniq -c" 2>/dev/null) || continue
        while read -r count pci iface ; do
            [ -n "$count" ] && [ -n "$pci" ] && [ -n "$iface" ] || continue
            ERR_MSG+="$node $pci $iface: $count firmware command timeouts in the last $window_min min\n"
            if [ "$ERR_CODE" = "0" ] ; then
                ERR_CODE=2
                [ -n "$ERR_LOG" ] || ERR_LOG="journalctl -k -q --no-pager --since=-${window_min}min | grep bnxt_en | tail -n $ERR_LOGSIZE"
            fi
        done <<< "$res"
    done

    _health_fail_log
}

health_mtu_report()
{
    _health_report ${FUNCNAME[0]}
}

health_mtu_check()
{
    local netpth=/sys/class/net
    declare -A ifcs_mtus

    for ifc in $(ls -1 $netpth | egrep -v '^veth|^tap|^lo|^eth|^bonding_masters') ; do
        ifcs_mtus[$ifc]=$(cat $netpth/$ifc/mtu | xargs)
    done
    for ifc in ${!ifcs_mtus[@]}; do
        if ! cmd "if ip link show $ifc >/dev/null 2>&1 ; then ip link show $ifc | grep -q -i \"mtu ${ifcs_mtus[$ifc]}\" ; fi" >/dev/null 2>&1 ; then
            ERR_CODE=1
            ERR_LOG+="ip link show"
        fi
    done

    _health_fail_log
}

health_dns_report()
{
    _health_report ${FUNCNAME[0]}
}

health_dns_check()
{
    local node res rc ms ns
    for node in "${CUBE_NODE_LIST_HOSTNAMES[@]}" ; do
        # one reverse lookup per nameserver via dig (getent falls back to nss myhostname):
        # 1s per try, 4 rounds, a new name each try; NG only if no nameserver answers
        res=$(timeout $((SRVSTO + 5)) ssh -n root@$node \
              "ns=\$(awk '/^nameserver/{print \$2}' /etc/resolv.conf | paste -sd' ' -); rc=0; s=\$(date +%s%N); \
               if [ -n \"\$ns\" ] ; then rc=124; s=\$(date +%s%N); for i in 1 2 3 4 ; do for n in \$ns ; do \
                 dig +time=1 +tries=1 +noall +comments -x 10.\$((RANDOM % 256)).\$((RANDOM % 256)).\$((RANDOM % 254 + 1)) @\$n 2>/dev/null | grep -q 'status:' && { rc=0; break 2; }; \
               done; done; fi; \
               echo \$rc \$(( (\$(date +%s%N) - s) / 1000000 )) \${ns// /,}" 2>/dev/null)
        rc= ms= ns=
        read -r rc ms ns <<< "$res"
        if [ -z "$rc" ] || [ -z "$ms" ] ; then
            ERR_CODE=1
            ERR_MSG+="$node dns lookup could not be run\n"
        elif [ "$rc" = "124" ] ; then
            ERR_CODE=1
            ERR_MSG+="$node no nameserver answered (nameservers: ${ns:-none})\n"
        elif [ "$rc" != "0" ] ; then
            ERR_CODE=1
            ERR_MSG+="$node dns lookup failed (rc $rc)\n"
        else
            ERR_MSG+="$node DNS lookup took $(printf '%d.%03d' $((ms / 1000)) $((ms % 1000))) sec\n"
        fi
    done

    _health_fail_log
}

health_clock_report()
{
    _health_report ${FUNCNAME[0]}
}

health_clock_check()
{
    local times=$(cmd -v "date +%s" | cut -d"|" -f3 | sed "/^$/d" | sort)
    local timea=$(echo "$times" | head -1)
    local timeb=$(echo "$times" | tail -1)
    local delta=$(expr ${timeb:-0} - ${timea:-0})

    if [ $delta -gt 10 ] ; then
        ERR_CODE=1
        ERR_MSG+="Biggest time gap between nodes is ${delta}s\n"
        ERR_LOG="date +%s"
    fi

    _health_fail_log
}

_health_clock_auto_repair()
{
    health_clock_repair
}

health_clock_repair()
{
    for node in "${CUBE_NODE_LIST_HOSTNAMES[@]}" ; do
        remote_run $node $HEX_SDK ntp_makestep
    done
}

health_settings_report()
{
    _health_report ${FUNCNAME[0]}
}

health_settings_check()
{
    local num_node=${#CUBE_NODE_LIST_HOSTNAMES[@]}

    for V in $(cat $SETTINGS_TXT | egrep -v "^#|^$" | cut -d"=" -f1 | sed 's/ $//' | tr "." "_") ; do
        local CNT_UNIQ=$(cmd -v "source $HEX_TUN $SETTINGS_TXT ; echo \$T_${V}" | cut -d"|" -f3 | sort -u | wc -l)
        ERR_MSG+="`cmd -v \"source $HEX_TUN $SETTINGS_TXT ; echo \\$HOSTNAME ${V}=\\$T_${V}\"`\n"
        case $V in
            cubesys_role|cubesys_cpu_profile|cubesys_mgmt_cidr|cubesys_control_vip|cubesys_overlay|cubesys_provider|cubesys_storage|cubesys_management|net_if_*|ntp_server|cubesys_probeusb)
                if [ ${CNT_UNIQ:-0} -ne 1 ] ; then
                    ERR_MSG+="ignored\n"
                    continue
                fi
                ;;
            *_alert_*)
                CNT_UNIQ=$(timeout $SRVTO $HEX_SDK cmd -cv "source $HEX_TUN $SETTINGS_TXT ; echo \$T_${V}" | cut -d"|" -f3 | sort -u | wc -l)
                if [ ${CNT_UNIQ:-0} -ne 1 ] ; then
                    ERR_MSG+="mismatched ${V}\n"
                    ERR_CODE=1
                fi
                ;;
            net_hostname)
                if [ ${CNT_UNIQ:-0} -ne ${num_node:-3} ] ; then
                    ERR_MSG+="mismatched ${V}\n"
                    ERR_CODE=2
                fi
                ;;
            *)
                if [ ${CNT_UNIQ:-0} -ne 1 ] ; then
                    ERR_MSG+="mismatched ${V}\n"
                    ERR_CODE=3
                fi
                ;;
        esac
    done

    if ! $HEX_CFG check_keycloak_admin_password ; then
        ERR_MSG+="wrong keycloak admin password\n"
        ERR_CODE=4
    fi

    _health_fail_log
}

health_bootstrap_report()
{
    _health_report ${FUNCNAME[0]}
}

health_bootstrap_check()
{
    for node in "${CUBE_NODE_LIST_HOSTNAMES[@]}" ; do
        # not remote_run: its Error exits the loop
        if ! is_sshable $node || ! ssh root@$node stat $CUBE_DONE >/dev/null 2>&1 ; then
            ERR_CODE=1
            ERR_MSG+="$node services ... [n/a]\n"
            ERR_LOG="`journalctl -b | grep hex | grep -i -e error -e fail`\n"
        else
            ERR_MSG+="$node services ... [ready]\n"
        fi
    done

    _health_fail_log
}

health_license_report()
{
    ERR_MSG+="$(hex_cli -c license show)\n"
    _health_report ${FUNCNAME[0]}
}

health_license_check()
{
    for node in "${CUBE_NODE_LIST_HOSTNAMES[@]}" ; do
        remote_run $node $HEX_CFG license_check >/dev/null 2>&1
        local r=$?
        if [ $r -ne 0 -a $r -ne 1 -a $r -ne 252 ] ; then
            ERR_CODE=1
            ERR_MSG+="$node $(license_error_string $r)\n"
            ERR_LOG="hex_cli -c license show"
            break
        fi
    done

    _health_fail_log
}

# Identity + binary the Cube AI Advisor agent check inspects. Starting and
# stopping the unit stays hex_config's job (config_advisor.cpp) and
# advisor_agent_service_start's (sdk_advisor.sh); this is read-only.
ADVISOR_HEALTH_CERT=${ADVISOR_HEALTH_CERT:-/etc/cube/advisor-agent/agent.crt}
ADVISOR_HEALTH_BIN=${ADVISOR_HEALTH_BIN:-/usr/local/bin/cube-advisor-agent}
ADVISOR_HEALTH_CURRENT=${ADVISOR_HEALTH_CURRENT:-/etc/cube/advisor-agent/current-release}

health_advisor_report()
{
    _health_report ${FUNCNAME[0]}
}

# Fans out over CUBE_NODE_LIST_HOSTNAMES like health_rbd_target_check: the agent
# runs on every node, not only control nodes.
#
# No node enrolled is healthy, not a fault (fc_link's "no FC HBA" precedent), and
# a node without an identity is skipped. The faults are enrolled-but-inactive and
# enrolled-with-no-binary, each naming its nodes; the second takes priority,
# since only re-enrolment fixes it.
health_advisor_check()
{
    local node enrolled=() down=() missing=() outdated=() unapplied=() current=""

    for node in "${CUBE_NODE_LIST_HOSTNAMES[@]}" ; do
        remote_run $node stat "$ADVISOR_HEALTH_CERT" >/dev/null 2>&1 || continue
        enrolled+=("$node")
        if ! remote_run $node test -x "$ADVISOR_HEALTH_BIN" >/dev/null 2>&1 ; then
            missing+=("$node")
        elif ! is_remote_running $node "$ADVISOR_AGENT_UNIT_NAME" ; then
            down+=("$node")
        else
            # Not a fault: the Advisor named a newer agent than this node runs.
            # Said in the description so the operator hears it from cluster
            # check; nothing is changed for them (advisor upgrade does that).
            local want have
            want=$(remote_run $node cat "$ADVISOR_HEALTH_CURRENT" 2>/dev/null | tr -d '[:space:]')
            have=$(remote_run $node "$ADVISOR_HEALTH_BIN" version 2>/dev/null | awk '{ print $2 ; exit }')
            if [ -n "$want" ] && [ -n "$have" ] && [ "$want" != "$have" ] ; then
                outdated+=("$node")
                current=$want
            fi
        fi

        # The Advisor tells the agent its console origins on the first connect
        # it admits -- after a human verified this node, so long after
        # `advisor enroll` returned, with nothing else watching. An applied
        # record that differs is Skyline's federated login quietly refusing
        # whichever control node answers. An empty report means "not told
        # yet", never "withdraw every origin".
        local report applied
        report=$(remote_run $node "$HEX_SDK advisor_sso_report_read" 2>/dev/null)
        if [ -n "$report" ] ; then
            applied=$(remote_run $node cat "$ADVISOR_SSO_REPORTED_FILE" 2>/dev/null)
            [ "$report" = "$applied" ] || unapplied+=("$node")
        fi
    done
    if [ "${#outdated[@]}" -gt 0 ] ; then
        DESCRIPTION="agent $current available on: ${outdated[*]} (advisor upgrade)"
    fi

    if [ "${#enrolled[@]}" -eq 0 ] ; then
        DESCRIPTION="not enrolled"
        _health_fail_log
        return
    fi

    if [ "${#missing[@]}" -gt 0 ] ; then
        ERR_CODE=2
        ERR_MSG="agent binary missing on: ${missing[*]}"
    elif [ "${#down[@]}" -gt 0 ] ; then
        ERR_CODE=1
        ERR_MSG="agent not running on: ${down[*]}"
        ERR_LOG="journalctl -n $ERR_LOGSIZE -u $ADVISOR_AGENT_UNIT_NAME"
    elif [ "${#unapplied[@]}" -gt 0 ] ; then
        ERR_CODE=3
        ERR_MSG="console origins reported but not applied from: ${unapplied[*]}"
    fi

    _health_fail_log
}

# Code 1 (unit not active somewhere) only: restarting is cheap, so the auto
# path may as well do it. Code 2 (binary missing somewhere) needs re-enrolment
# -- no restart fixes that, and retrying it would only burn the auto-repair
# budget for nothing. Same action as the operator path, just gated -- see
# _health_clock_auto_repair for the same delegation.
_health_advisor_auto_repair()
{
    if [ "$ERR_CODE" == "1" ] || [ "$ERR_CODE" == "3" ] ; then
        health_advisor_repair
    fi
}

# Restarts the tunnel on every node that needs it, through $HEX_SDK on that node:
# hex_sdk auto-loads sdk_<MOD>*.sh, and advisor_agent_service_start already holds
# the unit-file and enable invariants. A node missing the binary is left alone.
health_advisor_repair()
{
    local node report applied
    for node in "${CUBE_NODE_LIST_HOSTNAMES[@]}" ; do
        remote_run $node stat "$ADVISOR_HEALTH_CERT" >/dev/null 2>&1 || continue
        remote_run $node test -x "$ADVISOR_HEALTH_BIN" >/dev/null 2>&1 || continue

        # From the node the Advisor told -- the only one holding the report;
        # advisor_sso_report_apply fans it out and rebuilds the derived files.
        report=$(remote_run $node "$HEX_SDK advisor_sso_report_read" 2>/dev/null)
        if [ -n "$report" ] ; then
            applied=$(remote_run $node cat "$ADVISOR_SSO_REPORTED_FILE" 2>/dev/null)
            [ "$report" = "$applied" ] || remote_run $node $HEX_SDK advisor_sso_report_apply
        fi

        is_remote_running $node "$ADVISOR_AGENT_UNIT_NAME" && continue
        remote_run $node $HEX_SDK advisor_agent_service_start
    done
}

health_etcd_report()
{
    ERR_MSG+="$($ETCDCTL endpoint health --cluster 2>&1)\n"
    _health_report ${FUNCNAME[0]}
}

# etcd-watch (core/etcd/etcd-watch.service) is the only reader of etcd on a node. It
# turns each cluster.* change into /etc/settings.cluster.json, /etc/hosts (through
# hex_config apply) and the pacemaker remotes (through cluster_map_update), and nothing
# polls or resyncs behind it. A node whose watcher is gone keeps its last cluster view
# for good while etcd itself stays healthy: #1336 found a master control 6 days stale
# that way, with every check passing.
#
# Appends to the caller's watch_down and behind arrays: the nodes whose watcher is not
# active, and the nodes whose /etc/revision -- the revision their last pull saw -- is
# older than the newest cluster.* change. That is the highest mod_revision among the
# cluster.* keys, not etcd's store revision: terraform keeps its state in this etcd as
# well (core/terraform/src/main.tf), so the store revision moves with no cluster.* event
# behind it and every healthy node's /etc/revision trails it. A deleted key leaves no
# mod_revision, so a missed removal shows as watch_down, or in health_nodelist_check,
# not in behind.
#
# Only nodes that finished their commit are judged: `cubectl this-node start` runs in
# it, so before /run/cube_commit_done a stopped watcher is a boot still in progress,
# which health_bootstrap_check reports. A node cmd cannot reach is skipped the same way;
# the link and bootstrap checks report it, and its next start pulls first.
_health_etcd_watch_scan()
{
    local want node ret state rev

    want=$($ETCDCTL get cluster. --prefix --keys-only -w json 2>/dev/null \
               | jq -r '[.kvs[]?.mod_revision] | max // empty' 2>/dev/null)

    while IFS='|' read -r node ret state ; do
        [ "$ret" = "0" ] && [ -n "$state" ] || continue
        read -r state rev <<< "$state"
        [[ "$rev" =~ ^[0-9]+$ ]] || rev=0
        if [ "$state" != "active" ] ; then
            watch_down+=("$node")
            ERR_MSG+="$node etcd-watch is $state\n"
        fi
        if [ -n "$want" ] && [ "$rev" -lt "$want" ] ; then
            behind+=("$node")
            ERR_MSG+="$node cluster config at revision $rev, etcd at $want\n"
        fi
    done < <(cmd -v '[ -e /run/cube_commit_done ] && echo $(systemctl is-active etcd-watch) $(cat /etc/revision 2>/dev/null)')
}

# Starts etcd-watch before re-syncing, so no change can fall between the two, then runs
# `cubectl tuning apply`: its hex_config apply is what rewrites /etc/hosts (the cluster
# module's commit), where a bare `tuning pull` would only refresh the files the check
# reads. Events missed while the watcher was down are not replayed.
_health_etcd_watch_repair()
{
    local nodes=$(printf '%s\n' "$@" | sort -u | xargs)

    [ -n "$nodes" ] || return 0
    cmd -n "$nodes" 'systemctl start etcd-watch ; cubectl tuning apply' >/dev/null 2>&1
}

health_etcd_check()
{
    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        if ! is_remote_running $node etcd ; then
            ERR_CODE=1
            ERR_MSG+="$node etcd is not running\n"
            ERR_LOG="journalctl -n $ERR_LOGSIZE -u etcd"
        fi
    done

    local total=$($ETCDCTL member list 2>/dev/null | wc -l)
    local online=$($ETCDCTL endpoint health --cluster 2>/dev/null | grep healthy | wc -l)
    if [ "$total" != "$online" -o $online -eq 0 ] ; then
        ERR_CODE=2
        ERR_MSG+="$online/$total etcd are online\n"
        ERR_LOG="$$HEX_SDK cmd ETCDCTL endpoint health --cluster"
    fi

    # The store's own faults above outrank a node that stopped reading it.
    local watch_down=() behind=()
    _health_etcd_watch_scan
    if [ "$ERR_CODE" = "0" ] ; then
        if [ ${#watch_down[@]} -gt 0 ] ; then
            ERR_CODE=3
            ERR_LOG="journalctl -n $ERR_LOGSIZE -u etcd-watch"
        elif [ ${#behind[@]} -gt 0 ] ; then
            ERR_CODE=4
            ERR_LOG="journalctl -n $ERR_LOGSIZE -u etcd-watch"
        fi
    fi

    _health_fail_log
}

# Code 3 only, and only on the nodes whose watcher is down: that is unambiguous and
# cheap to fix. A node that is behind with its watcher running may be a burst of
# changes still being applied, so code 4 is left to cluster check_repair. The etcd
# reseed in health_etcd_repair is never run from here.
_health_etcd_auto_repair()
{
    if [ "$ERR_CODE" == "3" ] ; then
        local watch_down=() behind=()
        _health_etcd_watch_scan
        _health_etcd_watch_repair "${watch_down[@]}"
    fi
}

health_etcd_repair()
{
    # Cluster view: a reseed is only safe for a MINORITY member while the rest keep
    # quorum. online = members reporting healthy (the down one is excluded).
    local total online
    total=$($ETCDCTL member list 2>/dev/null | wc -l)
    online=$($ETCDCTL endpoint health --cluster 2>/dev/null | grep -c healthy)

    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        local cntf=/tmp/health_etcd_${node}_reseed.count
        if is_remote_running $node etcd ; then
            rm -f "$cntf"
            continue
        fi

        # Nothing to restart or reseed on a node that cannot be reached, and
        # remote_systemd_restart would Error out of the whole repair on it, taking
        # the other members and the etcd-watch repair below with it.
        is_sshable $node || continue

        # etcd is down on $node -- try a plain restart first.
        remote_systemd_restart $node etcd

        # escalate after repeated failures: a member outside the compacted raft
        # log can never catch up via restart -- wipe + re-add (reset && join).
        # Only a minority member, quorum intact without it.
        local cnt=$(( $(cat "$cntf" 2>/dev/null || echo 0) + 1 ))
        echo "$cnt" > "$cntf"
        if [ "$cnt" -ge 3 ] && [ "$total" -ge 3 ] && [ "$online" -ge $(( total / 2 + 1 )) ] ; then
            echo "health_etcd_repair: reseeding etcd member $node (restart failed x$cnt, quorum $online/$total holds)" >&2
            # cmd, not Quiet remote_run: Quiet evals its arguments, so the && split
            # here and the join ran on this node instead of $node
            cmd -n "$node" 'cubectl this-node reset && cubectl this-node join' >/dev/null 2>&1
            rm -f "$cntf"
        fi
    done

    local watch_down=() behind=()
    _health_etcd_watch_scan
    _health_etcd_watch_repair "${watch_down[@]}" "${behind[@]}"
}

health_hacluster_report()
{
    ERR_MSG+="$(pcs status)\n"
    _health_report ${FUNCNAME[0]}
}

# 0: $2 is stopped on $1, 1: it is running, 2: unknown -- the ssh probe failed
# (124/255) twice. A failed probe is not a stopped service.
_health_remote_stopped()
{
    local i r
    for i in 1 2 ; do
        is_remote_running $1 $2
        r=$?
        case $r in
            0) return 1 ;;
            124|255) [ $i -eq 2 ] || sleep ${_HEALTH_PROBE_RETRY_WAIT:-3} ;;
            *) return 0 ;;
        esac
    done
    return 2
}

health_hacluster_check()
{
    local r
    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        _health_remote_stopped $node corosync
        r=$?
        if [ $r -eq 2 ] ; then
            ERR_MSG+="cannot reach $node to check corosync\n"
        elif [ $r -eq 0 ] ; then
            ERR_CODE=1
            ERR_MSG+="corosync on $node is not running\n"
            ERR_LOG="journalctl -n $ERR_LOGSIZE -u corosync"
        elif _health_remote_stopped $node pacemaker ; then
            ERR_CODE=2
            ERR_MSG+="pacemaker on $node is not running\n"
            ERR_LOG="journalctl -n $ERR_LOGSIZE -u pacemaker"
        elif _health_remote_stopped $node pcsd ; then
            ERR_CODE=3
            ERR_MSG+="pcsd on $node is not running\n"
            ERR_LOG="journalctl -n $ERR_LOGSIZE -u pcsd"
        fi
    done

    local status=$(pcs status 2>/dev/null)
    local total=${#CUBE_NODE_CONTROL_HOSTNAMES[@]}
    local online=$(echo "$status" | grep -i " online" | cut -d "[" -f2 | cut -d "]" -f1 | awk '{print NF}')
    if [ "$total" != "$online" ] ; then
        ERR_CODE=4
        ERR_MSG+="$online/$total nodes are online\n"
        ERR_LOG="pcs status"
    fi
    local offline=$(echo "$status" | grep -i " offline" | cut -d "[" -f3 | cut -d "]" -f1 | awk '{print NF}')
    if [ -n "$offline" ] ; then
        ERR_CODE=5
        ERR_MSG+="$offline nodes are offline\n"
        ERR_LOG="pcs status"
    fi

    local active_host=$(echo "$status" | awk '/IPaddr2/{print $5}')
    # is HA ?
    if [ -n "$active_host" ] ; then
        # cinder-volume
        if ! echo "$status" | grep -q "cinder-volume.*Started" ; then
            ERR_CODE=6
            ERR_MSG+="cinder-volume is not started\n"
            ERR_LOG="journalctl -n $ERR_LOGSIZE -u openstack-cinder-volume"
        fi

        # ovndb_servers
        if echo "$status" | grep -q "ovndb_servers.*FAILED" ; then
            ERR_CODE=7
            ERR_MSG+="ovndb_servers is not started\n"
            ERR_LOG="journalctl -n $ERR_LOGSIZE -u ovsdb-server"
        fi
    fi

    readarray node_array <<<"$(cubectl node list -r compute | awk -F',' '/compute/{print $1}' | sort)"
    declare -p node_array > /dev/null
    for node_entry in "${node_array[@]}"; do
        local node=$(echo $node_entry | head -c -1)
        if [ -n "$node" ] ; then
            _health_remote_stopped $node pcsd
            r=$?
            if [ $r -eq 2 ] ; then
                ERR_MSG+="cannot reach $node to check pcsd\n"
            elif [ $r -eq 0 ] ; then
                ERR_CODE=8
                ERR_MSG+="pcsd on $node is not running\n"
                ERR_LOG="journalctl -n $ERR_LOGSIZE -u pcsd"
            elif _health_remote_stopped $node pacemaker_remote ; then
                ERR_CODE=9
                ERR_MSG+="pacemaker_remote on $node is not running\n"
                ERR_LOG="journalctl -n $ERR_LOGSIZE -u pacemaker_remote"
            fi
        fi
    done

    local rtotal=$(cubectl node list -r compute | awk -F',' '/compute/{print $1}' | wc -l)
    local ronline=$(echo "$status" | grep -i " RemoteOnline" | cut -d "[" -f2 | cut -d "]" -f1 | awk '{print NF}')
    if [ -n "$ronline" -a "$rtotal" != "$ronline" ] ; then
        ERR_CODE=10
        ERR_MSG+="$ronline/$rtotal remote nodes are online\n"
    fi
    local roffline=$(echo "$status" | grep -i " RemoteOFFLINE" | cut -d "[" -f3 | cut -d "]" -f1 | awk '{print NF}')
    if [ -n "$roffline" ] ; then
        ERR_CODE=11
        ERR_MSG+="$roffline remote nodes are offline\n"
    fi

    # the repair restarts this node's Pacemaker: not on a blip. Two callers can
    # run the check seconds apart, so the NG also has to last 9 min.
    _HEALTH_REPAIR_CONFIRM=2 _HEALTH_REPAIR_CONFIRM_SECS=540 _health_fail_log
}

_health_hacluster_auto_repair()
{
    # Skip auto-repair unless all control nodes are ready (avoid churn while corosync reforms).
    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        remote_run $node "$HEX_SDK cube_node_ready" >/dev/null 2>&1 || return 0
    done
    # A compute that is still booting is not RemoteOnline yet. Wait for it, but
    # not for one that is down (ssh 255) or stuck in boot for 30 min.
    for node in "${CUBE_NODE_COMPUTE_HOSTNAMES[@]}" ; do
        timeout 10 ssh -o ConnectTimeout=5 -o BatchMode=yes root@$node \
            "$CUBE_BOOT_DONE_TEST || [ \$(cut -d. -f1 /proc/uptime) -ge 1800 ]" </dev/null >/dev/null 2>&1
        if [ $? -eq 1 ] ; then
            echo "auto repair skipped: $node is still booting" >> /var/log/health_hacluster_error.log
            return 0
        fi
    done
    health_hacluster_repair
    if [ $ERR_CODE -eq 6 ] ; then
        health_ceph_mds_repair
        health_cinder_repair
        pcs resource cleanup cinder-volume >/dev/null 2>&1
        pcs resource enable cinder-volume >/dev/null 2>&1
        pcs resource restart cinder-volume >/dev/null 2>&1
    fi
}

# 0 when the control side of "pcs status" ($1) has nothing wrong: every control
# node online and, with HA, cinder-volume started and ovndb_servers not failed
_health_hacluster_controls_ok()
{
    local status=$1
    local total=${#CUBE_NODE_CONTROL_HOSTNAMES[@]}
    local online=$(echo "$status" | grep -i " online" | cut -d "[" -f2 | cut -d "]" -f1 | awk '{print NF}')

    [ "$total" = "$online" ] || return 1
    ! echo "$status" | grep -iq " offline" || return 1
    if echo "$status" | grep -q "IPaddr2" ; then
        echo "$status" | grep -q "cinder-volume.*Started" || return 1
        ! echo "$status" | grep -q "ovndb_servers.*FAILED" || return 1
    fi
    return 0
}

health_hacluster_repair()
{
    local status=$(pcs status 2>/dev/null)
    local master=$CUBE_NODE_CONTROL_HOSTNAMES
    local num_ctrl=${#CUBE_NODE_CONTROL_HOSTNAMES[@]}
    local last_ctrl=${CUBE_NODE_CONTROL_HOSTNAMES[$((num_ctrl - 1))]}

    # self-heal: remove the legacy REVERSED 'vip with vaw' colocation that pins
    # the VIP onto vaw and can strand it on every node
    if pcs constraint --full 2>/dev/null | grep -q "colocation-vip-vaw-INFINITY" ; then
        pcs constraint delete colocation-vip-vaw-INFINITY >/dev/null 2>&1
        pcs resource cleanup vip >/dev/null 2>&1
    fi

    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        if remote_run $node "[ -e /etc/pacemaker/authkey ]" ; then
            Quiet -n remote_run $node "timeout $SRVSTO cubectl node rsync -r compute /etc/pacemaker/authkey"
            break
        fi
    done

    if is_cluster_rolling ; then
        echo 99 > /tmp/health_vip_error.count # disable auto repair
        echo 99 > /tmp/health_hacluster_error.count # disable auto repair
        for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
            if [ "x$node" = "x$HOSTNAME" -a "x$node" = "x$last_ctrl" ] ; then
                $HEX_SDK pacemaker_node_start $node
                cmd -co "pcs resource create vaw systemd:vaw op monitor interval=\"30s\" op start on-fail=\"ignore\" meta failure-timeout=\"60s\""
                cmd -co "pcs constraint colocation add vaw with vip score=INFINITY"
                cmd -co "pcs constraint order vip then vaw"
                for ctrl in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
                    cmd -co "pcs constraint location vaw prefers $ctrl --force"
                done
            elif [ "x$node" = "x$HOSTNAME" -a "x$node" = "x$master" ] ; then
                $HEX_SDK pacemaker_node_stop $node
            else
                # Peer already in the ring: don't restart it, just reconcile vaw.
                cmd -co "pcs resource remove vaw" # v3.0.0 or older doesn't have vaw, hindering VIP to start
            fi
        done
        # haproxy-ha belongs to pacemaker: only restart it where it already runs
        hex_sdk cmd -c "systemctl restart haproxy ; systemctl try-restart haproxy-ha"
    elif [ ! -e /etc/appliance/state/configured ] || [ -e /etc/appliance/state/cube_migration ] ; then
        for i in 1 2 3 ; do
            for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
                if [ "x$node" = "x$HOSTNAME" -a "x$node" = "x$master" ] ; then
                    $HEX_SDK pacemaker_cluster_stop # release existing vip, irrespective of which node it is on
                else
                    if [ "x$node" != "x$master" ] ; then
                        $HEX_SDK pacemaker_node_stop $node
                        $HEX_SDK pacemaker_node_start $master
                    fi
                fi
            done
            sleep 15
            if ! is_vip_active ; then
                if pcs resource status | grep -q vip ; then
                    Quiet -n pcs resource debug-start vip
                else
                    pcs resource create vip ocf:heartbeat:IPaddr2 ip="$(hex_sdk shared_ip)" op monitor interval="30s"
                fi
                sleep 10
            fi
            if is_vip_reachable ; then
                break
            else
                Quiet -n pcs resource clear vip 2>/dev/null
                Quiet -n pcs resource cleanup 2>/dev/null
            fi
        done
    elif [ $(cmd -cv "pcs status 2>/dev/null | grep \"vip.*St\"" | cut -d"|" -f3 | sort -u | wc -l) -gt 1 ] ; then
        # a split VIP can be transient while the CIB re-settles; skip the
        # disruptive restart mid-transition (a later pass handles a real split)
        if ! $HEX_SDK pacemaker_settled ; then
            Log "hacluster: cluster mid-transition (DC not S_IDLE) - deferring VIP restart, likely transient"
            return 0
        fi
        cmd -co $HEX_SDK pacemaker_node_restart
        for i in 1 2 3 4 5 ; do
            if ! is_vip_active || ! is_vip_reachable ; then
                $HEX_SDK pacemaker_cluster_restart
            fi
        done
    elif [ ! -e /etc/appliance/state/configured ] ; then
        if is_control_node ; then
            $HEX_SDK pacemaker_node_stop
            $HEX_SDK pacemaker_node_start
        fi
    else
        # Restart this node's Pacemaker only when the control side is what is
        # wrong: the restart takes a healthy node out of the cluster, and masakari
        # reads that as a failed host. A compute that is not RemoteOnline is
        # re-added below without it.
        local ctrl_ok=0
        _health_hacluster_controls_ok "$status" && ctrl_ok=1
        for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
            if [ "x$HOSTNAME" = "x$node" ] ; then
                [ $ctrl_ok -eq 1 ] || $HEX_SDK pacemaker_node_stop $node
                $HEX_SDK pacemaker_node_start $node
            else
                $HEX_SDK pacemaker_node_start $node
            fi
        done
        # wait for quorum and an idle DC before judging remote nodes
        for i in $(seq 1 36) ; do
            crm_mon -1 2>/dev/null | grep -q "partition with quorum" && $HEX_SDK pacemaker_settled && break
            sleep 5
        done
        local readd=()
        for node in "${CUBE_NODE_COMPUTE_HOSTNAMES[@]}" ; do
            if ! remote_run $node hex_sdk is_control_node ; then
                _health_hacluster_remote_back $node && continue
                remote_run $node "systemctl restart pcsd"
                Quiet -n hex_sdk pacemaker_remote_remove $node
                remote_run $node "systemctl stop pacemaker_remote"
                readd+=("$node")
            fi
        done

        for node in "${readd[@]}" ; do
            ! is_sshable $node || Quiet -n hex_sdk pacemaker_remote_add $node
        done
        for rsc in vip haproxy cinder-volume ovndb_servers-clone $(cubectl node list -r compute -j | jq -r .[].hostname) ; do
            Quiet -n pcs resource enable $rsc
        done
        Quiet -n pcs resource cleanup
        Quiet -n pcs resource clear vip
    fi
}

# 0 if the remote node is online now or within a short grace period
_health_hacluster_remote_back()
{
    local i
    for i in 1 2 3 4 5 6 ; do
        pacemaker_remote_online $1 && return 0
        sleep 5
    done
    return 1
}

health_rabbitmq_report()
{
    if [ "$VERBOSE" = "1" ] ; then
        rabbitmqctl --formatter table cluster_status
        #printf "\n"
        #printf "Queue HA stats\n"
        #rabbitmqctl list_queues name pid synchronised_slave_pids | sed '1,2d' | awk 'FNR <= 6'

        printf "\n"
        printf "Non-empty message queues\n"
        printf "msg     sub     queue\n"
        rabbitmqctl list_queues messages consumers name | sed '1,3d' | grep -v "^0"

        printf "\n"
        printf "Zero consumer queues\n"
        printf "sub     queue\n"
        rabbitmqctl list_queues consumers name | sed '1,3d' | grep "^0"

        printf "\n"
        printf "Unresponsive queues\n"
        printf "queue\n"
        rabbitmqctl list_unresponsive_queues | sed '1,2d'
    fi
    _health_report ${FUNCNAME[0]}
}

health_rabbitmq_check()
{
    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        if ! is_remote_running $node rabbitmq-server ; then
            ERR_CODE=1
            ERR_MSG+="rabbitmq on $node is not running\n"
            ERR_LOG="journalctl -n $ERR_LOGSIZE -u rabbitmq-server"
        fi
    done

    local config=${#CUBE_NODE_CONTROL_HOSTNAMES[@]}
    local stats=$($HEX_CFG status_rabbitmq)
    local online=$(echo $stats | jq -r .running_nodes[] | wc -l)
    local partition=$(echo $stats | jq -r .partitions[] | wc -l)

    if [ "$config" != "$online" ] ; then
        ERR_CODE=2
        ERR_MSG+="$online/$config nodes are online\n"
        ERR_LOG="$HEX_CFG status_rabbitmq"
    fi
    if [ "$partition" != "0" ] ; then
        ERR_CODE=3
        ERR_MSG+="$partition partitions exist\n"
        ERR_LOG="$HEX_CFG status_rabbitmq"
    fi

    Quiet -n $HEX_SDK rabbitmq_unhealthy_queue_clear

    _health_fail_log
}

# Code 3 is a partition. A node that is merely down (1, 2) may be stopped on
# purpose and is left to cluster check_repair. Unattended, a broker is only
# restarted: never reset, and never the wipe-and-reform in health_rabbitmq_repair.
_health_rabbitmq_auto_repair()
{
    if [ "$ERR_CODE" == "3" ] ; then
        _health_rabbitmq_rejoin no-reset
    fi
}

_health_rabbitmq_majority_view()
{
    local need=$(( ${#CUBE_NODE_CONTROL_HOSTNAMES[@]} / 2 + 1 ))
    local node stats=$($HEX_CFG status_rabbitmq 2>/dev/null)
    # A broker that does not answer says nothing about the others: one that refuses a
    # disabled feature flag stays down (#2164). A broker cut off by a partition sees
    # only its own side (#2261). Take the first view, this node's first, that sees a majority.
    for node in "" "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        [ -z "$node" ] || stats=$(remote_run $node "$HEX_CFG status_rabbitmq" 2>/dev/null)
        if [ $(echo "$stats" | jq -r '.running_nodes[]?' 2>/dev/null | grep -c .) -ge $need ] ; then
            echo "$stats"
            return 0
        fi
    done
    return 1
}

# $1 "no-reset": restart the brokers outside the majority, but do not reset one
_health_rabbitmq_rejoin()
{
    local mode=${1:-} stats seen
    stats=$(_health_rabbitmq_majority_view) || return 1
    local running=$(echo "$stats" | jq -r '.running_nodes[]?' 2>/dev/null)
    local seed=$(echo "$running" | head -1)
    local node partition outside=()
    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        echo "$running" | grep -qxF "rabbit@$node" || outside+=("$node")
    done
    if [ ${#outside[@]} -eq 0 ] ; then
        partition=$(echo "$stats" | jq '.partitions | length' 2>/dev/null)
        [ "${partition:-0}" -eq 0 ] || return 1
        return 0
    fi

    # Restarting only brokers outside the majority is the recovery in RabbitMQ's
    # partitions guide and what autoheal does: their state reloads from the majority,
    # and the majority's partition record clears once they stop.
    for node in "${outside[@]}" ; do
        remote_run $node "systemctl restart rabbitmq-server"
        [ "$mode" != "no-reset" ] || continue
        sleep 8
        # reset only on the seed's word that the node is still out: no answer is not that
        seen=$(remote_run ${seed#rabbit@} "$HEX_CFG status_rabbitmq" 2>/dev/null | jq -r '.running_nodes[]?' 2>/dev/null)
        if [ -n "$seen" ] && ! echo "$seen" | grep -qxF "rabbit@$node" ; then
            # stale/split mnesia: reset only this node and rejoin the core
            remote_run $node "rabbitmqctl stop_app ; rabbitmqctl reset ; rabbitmqctl join_cluster $seed ; rabbitmqctl start_app"
        fi
    done
    return 0
}

health_rabbitmq_repair()
{
    _health_rabbitmq_rejoin && return 0

    # No broker sees a majority, or one does but reports a partition without missing any node.
    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        remote_systemd_stop $node rabbitmq-server
        # quoted: each node wipes its own rabbit@<node>, not this node's file names
        remote_run $node "rm -rf /var/lib/rabbitmq/mnesia/*"
        remote_run $node rm -f $HEX_STATE_DIR/rabbitmq_cluster_done
    done

    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        remote_run $node $HEX_CFG restart_rabbitmq
        sleep 8
    done
}

health_mysql_report()
{
    if [ "$VERBOSE" = "1" ] ; then
        $MYSQL -u root -e "show global status like 'wsrep_cluster_status'" | grep wsrep_cluster_status
        $MYSQL -u root -e "show global status like 'wsrep_cluster_size'" | grep wsrep_cluster_size
        $MYSQL -u root -e "show global status like 'wsrep_local_state_comment'" | grep wsrep_local_state_comment
    fi
    _health_report ${FUNCNAME[0]}
}

health_mysql_check()
{
    local node_total=${#CUBE_NODE_CONTROL_HOSTNAMES[@]}
    local status=$($MYSQL -u root -e "show global status like 'wsrep_cluster_status'" | grep wsrep_cluster_status | awk '{print $2}')
    local online=$($MYSQL -u root -e "show global status like 'wsrep_cluster_size'" | grep wsrep_cluster_size | awk '{print $2}')
    local state=$($MYSQL -u root -e "show global status like 'wsrep_local_state_comment'" | grep wsrep_local_state_comment | awk '{print $2}')
    local active_total=$(cmd -v systemctl is-active mariadb | grep "|0|active$" | wc -l)
    if [ $node_total -eq 1 ] ; then
        if [ "$status" != "Disconnected" ] ; then
            ERR_CODE=1
            ERR_MSG+="mysql is disconnected\n"
            ERR_LOG="journalctl -n $ERR_LOGSIZE -u mariadb"
        fi
    else
        if [ "$node_total" != "$online" ] ; then
            ERR_CODE=2
            ERR_MSG+="$online/$node_total nodes are online\n"
            ERR_LOG="$MYSQL -u root -e \"show global status like 'wsrep_cluster_status'\""
        elif [ "$state" != "Synced" ] ; then
            ERR_CODE=3
            ERR_MSG+="mysql cluster doesn't sync-ed\n"
            ERR_LOG="$MYSQL -u root -e \"show global status like 'wsrep_local_state_comment'\""
        elif [ $"$node_total" != "$active_total" ] ; then
            ERR_CODE=4
            ERR_MSG+="$active_total/$node_total mariadb active\n"
        fi
    fi

    _health_fail_log
}

# Classify one control node for repair purposes.
#
# Reachability is tested first, and deliberately: asking galera whether a node is "in
# the cluster" means nothing on its own. A node the network cannot reach was evicted
# correctly -- the fault is power or network, galera is behaving exactly as designed,
# and bootstrapping a new cluster cannot bring that node back. It can only destroy the
# cluster the survivors still have.
#
# Prints one of: unreachable | joining | synced | down
_health_mysql_node_state()
{
    local node=$1 unit state

    is_sshable "$node" || { echo unreachable ; return 0 ; }

    # a joiner receiving an SST answers no query at all for as long as the transfer
    # runs -- the longest phase of joining, and its unit sitting in 'activating' is the
    # only signal available for it
    unit=$(remote_run $node "systemctl is-active mariadb 2>/dev/null")
    [ "x$unit" = "xactivating" ] && { echo joining ; return 0 ; }

    state=$(remote_run $node "mariadb -u root -N -e \"show status like 'wsrep_local_state_comment'\" 2>/dev/null | awk '{print \$2}'")
    case "$state" in
        Synced)                         echo synced  ;;
        Joining*|Joined|Donor/Desynced) echo joining ;;
        *)                              echo down    ;;
    esac
    return 0
}

# Is there anything here that a galera repair can actually act on? Only a control node
# that is reachable and whose mariadb is neither in the cluster nor on its way into it.
#
# health_mysql_check is strict on purpose -- wsrep_cluster_size equal to the control
# node count, every node Synced, every mariadb unit active -- and it must stay that
# way: that strictness is what makes it the right gate for a roll to advance on.
# But "the cluster is short a member" and "the cluster is broken" are different
# statements, and only the second one is repairable. A node still booting, a node
# taking a state transfer, a node behind a dead switch: the repair fixes none of them,
# and kill-mariadb-cluster-wide-then-bootstrap makes all of them worse.
_health_mysql_repairable()
{
    local node st down="" why=""
    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        st=$(_health_mysql_node_state $node)
        [ "x$st" = "xdown" ] && down="$down $node"
        why="$why $node=$st"
    done

    if [ -n "$down" ] ; then
        log_info "health_mysql_repair: repairing --${down} reachable but neither in the cluster nor joining (${why# })"
        return 0
    fi

    log_error "health_mysql_repair: nothing a galera repair can fix (${why# }) -- leaving the cluster alone"
    return 1
}

# $1 = attempt number within one health_mysql_repair call (1-based, default 1).
# Only the first attempt takes the datadir safety copy -- see the note on it below.
_health_mysql_repair()
{
    local attempt=${1:-1}
    local ts=$(date +%Y%m%d-%H%M%S)

    # If a galera primary is still live, rejoin it instead of bootstrapping (avoids split-brain).
    local primary=""
    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        if [ "$(remote_run $node "mariadb -u root -N -e \"show status like 'wsrep_cluster_status'\" 2>/dev/null | awk '{print \$2}'")" = "Primary" ] ; then
            primary=$node ; break
        fi
    done

    if [ -n "$primary" ] ; then
        # rejoin every non-Synced node: clear wedged unit, disarm bootstrap, plain start
        for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
            [ "$(remote_run $node "mariadb -u root -N -e \"show status like 'wsrep_local_state_comment'\" 2>/dev/null | awk '{print \$2}'")" = "Synced" ] && continue
            remote_run $node "systemctl kill -s KILL mariadb ; killall -9 mariadbd 2>/dev/null ; systemctl reset-failed mariadb ; rm -f /var/lib/mysql/mysql.sock ; sed -i 's/safe_to_bootstrap: 1/safe_to_bootstrap: 0/' /var/lib/mysql/grastate.dat ; systemctl start mariadb"
        done
        return 0
    fi

    # No primary: bootstrap a fresh cluster from the last control node, rest join.
    #
    # The safety copy of the datadir gets two bounds, because health_mysql_repair calls
    # this in a `for i in 1 2 3` loop and the health machinery can call that again: keep
    # at most one copy, and never make one there is no room for.
    #
    # Unbounded, this is how accept-3cc filled / to 100% twice -- six copies of a 4-8GB
    # datadir per node, ~100GB across the cluster, from repair loops whose attempts were a
    # minute apart. The first time it took ceph's mons down with ENOSPC for 8h; the second
    # it blew opensearch's 85% disk watermark, which turned the cluster red and stalled log
    # ingestion behind it. Either way the repair caused a worse outage than the one it was
    # sent to fix.
    #
    # The copy is a safety net, not a prerequisite, so when there is no room the repair
    # still goes ahead -- refusing to repair a database because the disk is full would be
    # its own kind of wrong.
    # Done per node rather than with a single `cmd -c` so the decision is made against
    # each node's own disk, and so the skip can be reported with log_error -- cmd ships a
    # bare string over ssh, where the sdk's log helpers do not exist.
    #
    # One copy per repair, not one per attempt: health_mysql_repair calls this up to
    # three times and every attempt bootstraps from the same datadir, so the second and
    # third copies are of state the first already captured -- they cost another full
    # datadir of disk and a few GB of I/O against a database that is trying to start,
    # and buy nothing.
    local node dsz free
    if [ "${attempt:-1}" -le 1 ] ; then
        for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
            remote_run $node "rm -rf /var/lib/mysql-${node}-*"
            dsz=$(remote_run $node "du -sm /var/lib/mysql 2>/dev/null | cut -f1")
            free=$(remote_run $node "df -Pm /var/lib | awk '{print \$4}' | tail -1")
            if [ "${free:-0}" -gt $(( ${dsz:-0} * 2 )) ] ; then
                remote_run $node "cp -rp /var/lib/mysql /var/lib/mysql-${node}-${ts}"
            else
                log_error "_health_mysql_repair: $node has ${free}MB free, under 2x its ${dsz}MB datadir -- skipping the safety copy and repairing without it"
            fi
        done
    fi
    local cnt=0
    for node in $(for n in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do echo $n ; done | tac) ; do
        ((cnt++))
        if [ $cnt -eq 1 ] ; then # last control node
            remote_run $node "systemctl kill -s KILL mariadb ; killall -9 mariadbd 2>/dev/null ; systemctl reset-failed mariadb ; sed -i 's/safe_to_bootstrap: 0/safe_to_bootstrap: 1/' /var/lib/mysql/grastate.dat"
            remote_run $node galera_new_cluster
            remote_run $node "sed -i 's/safe_to_bootstrap: 1/safe_to_bootstrap: 0/' /var/lib/mysql/grastate.dat"
        else
            remote_systemd_start $node mariadb
        fi
    done
}

health_mysql_repair()
{
    # Repair only a cluster that is actually broken -- see _health_mysql_repairable.
    # Every boot reaches here (PostBootRecovery -> cluster_check_repair_async ->
    # hex_cli -c cluster check_repair -> the mysql entry of the full service suite),
    # and the only readiness it passes through is cube_cluster_ready, which checks
    # three marker files and says nothing about wsrep. Without this gate the repair
    # fires on a galera cluster that is merely still assembling itself.
    if [ ${#CUBE_NODE_CONTROL_HOSTNAMES[@]} -gt 1 ] && ! _health_mysql_repairable ; then
        return 0
    fi

    # Restart only the nodes that need it. This was a blanket `cmd -cor` across every
    # control node, so one failed member took the whole galera cluster down with it --
    # the survivors were Synced and serving, and got killed to "repair" a peer. During
    # a roll that is the difference between a cluster short one node and no cluster at
    # all. A node that is already Synced is left alone; one the network cannot reach
    # cannot be restarted anyway.
    #
    # mariadb.service is SendSIGKILL=no, so a hung stop wedges the unit: try restart,
    # else force-clear the wedge (kill + reset-failed) and start. Reverse order, one at
    # a time, as before.
    local node st
    for node in $(for n in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do echo $n ; done | tac) ; do
        st=$(_health_mysql_node_state $node)
        [ "x$st" = "xsynced" -o "x$st" = "xunreachable" ] && continue
        remote_run $node "timeout $SRVTO systemctl restart mariadb || { systemctl kill -s KILL mariadb ; killall -9 mariadbd 2>/dev/null ; systemctl reset-failed mariadb ; systemctl start mariadb ; }"
    done
    if ! health_mysql_check ; then
        # multiple attempts to fix is needed, especially after rolling-upgrade.
        # The attempt number goes with the call: only the first takes a datadir copy.
        for i in 1 2 3 ; do
            _health_mysql_repair $i
            if health_mysql_check ; then
                break
            fi
        done
    fi
}

health_vip_report()
{
    _health_report ${FUNCNAME[0]}
}

health_vip_check()
{
    local active_host=$(pcs status 2>/dev/null | awk '/IPaddr2/{print $5}')
    DESCRIPTION="non-HA"
    ERR_LOG="pcs status"

    local master=$CUBE_NODE_CONTROL_HOSTNAMES
    if ! cube_node_ready && [ "x$HOSTNAME" != "x$master" ] ; then
        ERR_CODE=6
        ERR_MSG="`$HEX_SDK -x cube_node_ready`"
    elif ! is_control_node ; then
        ERR_MSG="not control node"
    elif [ -n "$active_host" ] ; then
        for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
            local ipcidr=$(ssh -o ConnectTimeout=3 root@$node 2>/dev/null ip addr list | awk '/ secondary /{print $2}')
            local ipaddr=$(echo $ipcidr | cut -d"/" -f1)
            if [ "$node" == "$active_host" ] ; then
                DESCRIPTION="$ipcidr@$active_host"
                ERR_MSG=$DESCRIPTION
                old_vip=$(_event_records health 10 component=vip | jq -r '.[].detail' | grep -E "^[0-9.]+/[0-9]+@[A-Za-z0-9._-]+$" | head -1)
                if [  "x$ipcidr" != "x" -a "x$old_vip" != "x" -a "$old_vip" != "$DESCRIPTION" -a "$HOSTNAME" == "$active_host" ] ; then
                    # in case of instanceha, repair has to happen while not all nodes are bootstrapped
                    rm -f /tmp/health_neutron_error.count
                    ERR_CODE=1 _health_neutron_auto_repair
                    ERR_CODE=4
                elif [ $(cmd -v "arping -c 1 -w 1 $ipaddr >/dev/null && arp -n $ipaddr" | cut -d"|" -f3 | grep "^${ipaddr}" | awk '{print $1, $3}' | sort -u | wc -l) -gt 1 ] ; then
                    ERR_CODE=3
                    ERR_LOG="arp -e -n $ipaddr"
                elif [ -z "$ipcidr" ] ; then
                    ERR_CODE=1
                fi
            else
                if [ -n "$ipcidr" ] ; then
                    ERR_CODE=2
                    ERR_LOG="ip addr show"
                fi
            fi
        done
    else
        if [ ${#CUBE_NODE_CONTROL_HOSTNAMES[@]} -ge 3 ] ; then
            ERR_CODE=5
        elif ! Quiet pcs status 2>/dev/null ; then
            ERR_LOG="systemctl status pcsd pacemaker corosync"
            ERR_CODE=6
        fi
    fi

    _health_fail_log
}

_health_vip_auto_repair()
{
    cmd "arp -d $ipaddr ; arping -c 1 -w 1 $ipaddr"
}

health_vip_repair()
{
    health_hacluster_repair
    pcs property set stonith-enabled=false

    local active_host=$(pcs status 2>/dev/null | awk '/IPaddr2/{print $5}')
    if cubectl node list -r control -j | jq -r .[].hostname | grep -q "^${active_host:-NOVIP}$" ; then
        for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
            local ipaddr=$(ssh -o ConnectTimeout=3 root@$node 2>/dev/null ip addr list | awk '/ secondary /{print $2}')
            local ifname=$(ssh -o ConnectTimeout=3 root@$node 2>/dev/null ip addr list | awk '/ secondary /{print $NF}')
            if [ "$node" == "$active_host" ] ; then
                if [ -z "$ipaddr" ] ; then
                    pcs resource disable vip
                    pcs resource enable vip
                    cmd "arp -d $ipaddr ; arping -c 1 -w 1 $ipaddr"
                fi
            else
                if [ -n "$ipaddr" ] ; then
                    ip addr del $ipaddr dev $ifname
                fi
            fi
        done
    fi
    # if first time setup not completed or cluster in rolling upgrade process, ensure master node has VIP
    if [ ! -e /etc/appliance/state/configured ] || is_cluster_rolling ; then
        # Wait (<=60s) for stable all-online membership before moving the VIP.
        for _w in $(seq 1 12) ; do
            local _st=$(pcs status 2>/dev/null)
            local _online=$(echo "$_st" | grep -i " online" | cut -d "[" -f2 | cut -d "]" -f1 | awk '{print NF}')
            if [ "$_online" = "${#CUBE_NODE_CONTROL_HOSTNAMES[@]}" ] && ! echo "$_st" | grep -qiE "pending|in progress" ; then
                break
            fi
            sleep 5
        done
        local master=$CUBE_NODE_CONTROL_HOSTNAMES
        if remote_run $master "pcs resource status vip" | grep -q Started ; then
            for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
                if remote_run $master "pcs resource status vip" | grep "Started ${master}$" ; then
                    break
                else
                    remote_run $master "pcs resource clear vip 2>/dev/null"
                    remote_run $master "pcs resource move vip 2>/dev/null"
                    sleep 10
                fi
            done
        fi
    fi
}

health_haproxy_ha_report()
{
    local active_host=$(pcs status 2>/dev/null | awk '/haproxy-ha/{print $5}')
    if [ -n "$active_host" ] ; then
        DESCRIPTION="$ipaddr@$active_host"
        ERR_MSG+="($active_host)\n"
        ERR_LOG="$HEX_SDK haproxy_stats /run/haproxy/admin.sock"
    else
        DESCRIPTION="non-HA"
    fi
    _health_report ${FUNCNAME[0]}
}

health_haproxy_ha_check()
{
    local active_host=$(pcs status 2>/dev/null | awk '/haproxy-ha/{print $5}')
    if [ -n "$active_host" ] ; then
        for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
            if [ "$node" == "$active_host" ] ; then
                if ! is_remote_running $node haproxy-ha ; then
                    ERR_CODE=1
                    ERR_MSG+="haproxy-ha on $node is not running\n"
                    ERR_LOG="journalctl -n $ERR_LOGSIZE -u haproxy-ha"
                fi
            fi
        done
    fi

    _health_fail_log
}

health_haproxy_ha_repair()
{
    local active_host=$(pcs status 2>/dev/null | awk '/haproxy-ha/{print $5}')
    if [ -n "$active_host" ] ; then
        for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
            if [ "$node" == "$active_host" ] ; then
                if ! is_remote_running $node haproxy-ha ; then
                    remote_systemd_restart $node haproxy-ha
                fi
            fi
        done
    fi
}

health_haproxy_report()
{
    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        ERR_MSG+="($node)\n"
        ERR_LOG="$HEX_SDK haproxy_stats /run/haproxy/admin-local.sock"
    done
    _health_report ${FUNCNAME[0]}
}

health_haproxy_check()
{
    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        if ! is_remote_running $node haproxy >/dev/null 2>&1 ; then
            ERR_CODE=1
            ERR_MSG+="haproxy on $node is not running\n"
            ERR_LOG="journalctl -n $ERR_LOGSIZE -u haproxy"
        fi
    done

    _health_fail_log
}

health_haproxy_repair()
{
    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        if ! is_remote_running $node haproxy >/dev/null 2>&1 ; then
            remote_systemd_restart $node haproxy
        fi
    done
}

health_httpd_report()
{
    _health_report ${FUNCNAME[0]}
}

health_httpd_check()
{
    ERR_LOG="systemctl status httpd"
    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        if ! is_remote_running $node httpd ; then
            ERR_CODE=1
            ERR_MSG+="httpd on $node is not running\n"
        fi
        local i=2
        # 8070 was monasca-api's vhost and went with it in issue #672 phase 4. Left in this
        # list it is the one thing that turns every control node's httpd check NG on a
        # cluster where nothing is wrong.
        for port in 5000 8778 5443 ; do
            $CURL -sf http://$node:$port >/dev/null
            # 0: ok, 22: http error (page not found)                                                                                                                                                                                                      
            if [ "$?" -ne "0" -a "$?" -ne "22" ] ; then
                ERR_CODE=$i
                ERR_MSG+="missing port ${node}:${port}\n"
            fi
        done

        if ! is_edge_node ; then
            # barbican(9311) is gunicorn behind the httpd reverse proxy, a dead
            # gunicorn answers 503 which curl reports as 22, so probe the unit too
            if ! is_remote_running $node openstack-barbican-api ; then
                ERR_CODE=$i
                ERR_MSG+="openstack-barbican-api on $node is not running\n"
            fi
            if ! is_remote_running $node openstack-barbican-keystone-listener ; then
                ERR_CODE=$i
                ERR_MSG+="openstack-barbican-keystone-listener on $node is not running\n"
            fi
            $CURL -sf http://$node:9311/healthcheck >/dev/null
            if [ "$?" -ne "0" -a "$?" -ne "22" ] ; then
                ERR_CODE=$i
                ERR_MSG+="http port 9311 on $node doesn't respond\n"
            fi
        fi
    done

    _health_fail_log
}

health_httpd_repair()
{
    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        if ! cmd -c "[ \$(ls -1 /var/www/certs/ | wc -l) -eq 3 ]" ; then
            if remote_run $node "[ \$(ls -1 /var/www/certs/ | wc -l) -eq 3 ]" ; then
                remote_run $node cubectl node rsync /var/www/certs
            fi
        fi
    done
    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        if ! is_remote_running $node httpd ; then
            remote_systemd_restart $node httpd
        fi
        for port in 9090 8776 5000 8778 ; do
            $CURL -sf http://$node:$port >/dev/null
            # 0: ok, 22: http error (page not found)
            if [ "$?" -ne "0" -a "$?" -ne "22" ] ; then
                remote_systemd_restart $node httpd
            fi
        done

        if ! is_edge_node ; then
            # barbican(9311), httpd only proxies it so restarting httpd cannot
            # bring the port back, the gunicorn unit behind the socket has to
            if ! is_remote_running $node openstack-barbican-api ; then
                remote_systemd_restart $node openstack-barbican-api
            fi
            if ! is_remote_running $node openstack-barbican-keystone-listener ; then
                remote_systemd_restart $node openstack-barbican-keystone-listener
            fi
            $CURL -sf http://$node:9311/healthcheck >/dev/null
            # 0: ok, 22: http error (page not found)
            if [ "$?" -ne "0" -a "$?" -ne "22" ] ; then
                remote_systemd_restart $node openstack-barbican-api
                remote_systemd_restart $node httpd
            fi
        fi
    done
}

health_nginx_report()
{
    _health_report ${FUNCNAME[0]}
}

health_nginx_check()
{
    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        if ! is_remote_running $node nginx >/dev/null 2>&1 ; then
            ERR_CODE=1
            ERR_MSG+="nginx on $node is not running\n"
            ERR_LOG="journalctl -n $ERR_LOGSIZE -u nginx"
        fi
        local i=2
        # ui(8083)
        # skyline(9999)
        for port in 8083 9999 ; do
            $CURL -sf http://$node:$port >/dev/null
            # 0: ok, 22: http error (page not found)
            if [ "$?" -ne "0" -a "$?" -ne "22" ] ; then
                ERR_CODE=$i
                ERR_MSG+="http port $port on $node doesn't respond\n"
                ERR_LOG="netstat -tunpl | grep $port"
            fi
            let "i = $i + 1"
        done
    done

    _health_fail_log
}

_health_nginx_auto_repair()
{
    if [ "$ERR_CODE" == "1" ] ; then
        for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
            if ! is_remote_running $node nginx >/dev/null 2>&1 ; then
                remote_systemd_restart $node nginx
            fi
        done
    elif [ "$ERR_CODE" == "2" ] ; then
        for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
            $CURL -sf http://$node:8083 >/dev/null
            # 0: ok, 22: http error (page not found)
            if [ "$?" -ne "0" -a "$?" -ne "22" ] ; then
                remote_systemd_restart $node nginx
            fi
        done
    elif [ "$ERR_CODE" == "3" ] ; then
        for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
            $CURL -sf http://$node:9999 >/dev/null
            # 0: ok, 22: http error (page not found)
            if [ "$?" -ne "0" -a "$?" -ne "22" ] ; then
                remote_systemd_restart $node nginx
            fi
        done
    fi
}

health_nginx_repair()
{
    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        if ! is_remote_running $node nginx >/dev/null 2>&1 ; then
            remote_systemd_restart $node nginx
        fi

        # ui(8083)
        # skyline(9999)
        for port in 8083 9999 ; do
            $CURL -sf http://$node:$port >/dev/null
            # 0: ok, 22: http error (page not found)
            if [ "$?" -ne "0" -a "$?" -ne "22" ] ; then
                remote_systemd_restart $node nginx
            fi
        done
    done
}

health_api_report()
{
    _health_report ${FUNCNAME[0]}
}

health_api_check()
{
    local port=8082
    local api_log="/var/log/cube-cos-api/cube-cos-api.log"

    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        if ! is_remote_running $node cube-cos-api >/dev/null 2>&1 ; then
            ERR_CODE=1
            ERR_MSG+="cube-cos-api on $node is not running\n"
            ERR_LOG="journalctl -n $ERR_LOGSIZE -u cube-cos-api"
            continue
        fi

        if [ -e $api_log ] ; then
            tail -n 10 $api_log | grep -q "saml client not found"
            if [ "$?" -eq 0 ] ; then
                ERR_CODE=2
                ERR_MSG+="saml client is not ready for cube-cos-api\n"
                ERR_LOG="tail -n 10 $api_log"
                continue
            fi
        fi

        $CURL -sf http://$node:$port >/dev/null
        # 0: ok, 22: http error (page not found)
        if [ "$?" -ne "0" -a "$?" -ne "22" ] ; then
            ERR_CODE=3
            ERR_MSG+="http port $port on $node doesn't respond\n"
            ERR_LOG="netstat -tunpl | grep $port"
        fi
    done

    _health_fail_log
}

_health_api_auto_repair()
{
    if [ "$ERR_CODE" == "1" ] ; then
        for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
            if ! is_remote_running $node cube-cos-api >/dev/null 2>&1 ; then
                remote_systemd_restart $node cube-cos-api
            fi
        done
    elif [ "$ERR_CODE" == "2" ] || [ "$ERR_CODE" == "3" ] ; then
        $HEX_SDK api_idp_config $(public_host)
        for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
            $CURL -sf http://$node:8082 >/dev/null
            # 0: ok, 22: http error (page not found)
            if [ "$?" -ne "0" -a "$?" -ne "22" ] ; then
                remote_systemd_restart $node cube-cos-api
            fi
        done
    fi
}

health_api_repair()
{
    $HEX_SDK api_idp_config $(public_host)
    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        if ! is_remote_running $node cube-cos-api >/dev/null 2>&1 ; then
            remote_systemd_restart $node cube-cos-api
        fi
        
        $CURL -sf http://$node:8082 >/dev/null
        # 0: ok, 22: http error (page not found)
        if [ "$?" -ne "0" -a "$?" -ne "22" ] ; then
            remote_systemd_restart $node cube-cos-api
        fi
    done
}

health_skyline_report()
{
    _health_report ${FUNCNAME[0]}
}

health_skyline_check()
{
    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        if ! is_remote_running $node nginx >/dev/null 2>&1 ; then
            ERR_CODE=1
            ERR_MSG+="nginx on $node is not running\n"
            ERR_LOG="systemctl status nginx"
        fi
        if ! is_remote_running $node skyline-apiserver >/dev/null 2>&1 ; then
            ERR_CODE=2
            ERR_MSG+="skyline-apiserver on $node is not running\n"
            ERR_LOG="systemctl status skyline-apiserver"
        fi
    done

    _health_fail_log
}

health_skyline_repair()
{
    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        if ! is_remote_running $node nginx >/dev/null 2>&1 ; then
            remote_systemd_restart $node nginx
        fi
        if ! is_remote_running $node skyline-apiserver >/dev/null 2>&1 ; then
            remote_systemd_restart $node skyline-apiserver
        fi
    done
}

health_memcache_report()
{
    _health_report ${FUNCNAME[0]}
}

health_memcache_check()
{
    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        if ! is_remote_running $node memcached ; then
            ERR_CODE=1
            ERR_MSG+="memcached on $node is not running\n"
            ERR_LOG="journalctl -n $ERR_LOGSIZE -u memcached"
        fi
    done

    _health_fail_log
}

health_memcache_repair()
{
    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        remote_systemd_restart $node memcached
    done
}

health_keycloak_report()
{
    ERR_MSG+="`$HEX_CFG status_keycloak`\n"
    _health_report ${FUNCNAME[0]}
}

health_keycloak_check()
{
    if ! $HEX_CFG check_keycloak 2>/dev/null ; then
        ERR_CODE=1
        ERR_MSG+="`$HEX_CFG status_keycloak ; k3s kubectl get events -n keycloak | grep -v -i normal | head`\n"
        ERR_LOG+="k3s kubectl describe node $HOSTNAME"
    fi

    _health_fail_log
}

health_keycloak_repair()
{
    $HEX_CFG repair_keycloak
}

health_ceph_report()
{
    ERR_MSG+="`$CEPH -s`\n"
    _health_report ${FUNCNAME[0]}
}

# Returns 0 if ceph has a blocking health check (data unavailable, capacity,
# corruption, no quorum); 1 if only transient recovery checks are non-OK.
_ceph_blocking_health()
{
    local stats="${1:-$($CEPH status -f json 2>/dev/null)}"
    local c
    for c in $(echo "$stats" | jq -r '.health.checks | keys[]' 2>/dev/null) ; do
        case "$c" in
            PG_AVAILABILITY|OSD_FULL|OSD_BACKFILLFULL|OSD_NEARFULL|\
            POOL_FULL|POOL_NEAR_FULL|POOL_BACKFILLFULL|\
            PG_BACKFILL_FULL|PG_RECOVERY_FULL|PG_DAMAGED|OSD_SCRUB_ERRORS|\
            MON_DOWN|MON_CLOCK_SKEW|FS_WITH_FAILED_MDS|MDS_ALL_DOWN|MDS_DAMAGE)
                return 0 ;;
        esac
    done
    return 1
}

health_ceph_check()
{
    local stats=$($CEPH status -f json)
    local service_stats="$(echo $stats | jq -r .health.status)"

    ERR_LOG="journalctl -n $ERR_LOGSIZE -u ceph-mon@$HOSTNAME"
    if [ "$service_stats" != "HEALTH_OK" ] && _ceph_blocking_health "$stats" ; then
        [ "$service_stats" = "HEALTH_ERR" ] && ERR_CODE=2 || ERR_CODE=1
    fi

    ERR_MSG="`$CEPH health detail`"

    # a pool below the cluster's replica count loses data with one disk
    # (cache pools are sized below it on purpose)
    local want=$($CEPH config get mon osd_pool_default_size 2>/dev/null) low
    if [ "${ERR_CODE:-0}" = "0" ] && [ -n "$want" ] ; then
        low=$($CEPH osd pool ls detail -f json 2>/dev/null | jq -r --argjson w "$want" '.[] | select(.size < $w) | .pool_name' | grep -vxE "$BUILTIN_CACHEPOOL|$BUILTIN_EPHEMERAL|.*-cache")
        [ -n "$low" ] && ERR_CODE=3 && ERR_MSG+="pools below replica size $want: $(echo $low)\n"
    fi
    _health_fail_log
}

_health_ceph_auto_repair()
{
    if [ "$ERR_CODE" == "1" ] ; then
        if $CEPH health detail | grep "application not enabled on pool '.mgr'" ; then
            Quiet -n $CEPH osd pool application enable .mgr mgr
        fi
    fi
}

health_ceph_mon_report()
{
    _health_report ${FUNCNAME[0]}
}

health_ceph_mon_check()
{
    local stats=$($CEPH status -f json)
    local total=$(echo $stats | jq -r .monmap.num_mons)
    local online=$(echo $stats | jq -r .quorum_names[] | wc -l)

    ERR_LOG="systemctl status ceph-mon@*"
    if echo $stats | jq -r .health.checks.MON_MSGR2_NOT_ENABLED.summary.message | grep -q "have not enabled msgr2" ; then
        ERR_CODE=1
    elif [ "$total" != "$online" ] ; then
        ERR_CODE=2
    elif echo $stats | jq -r .health | grep -q "mon.* has slow ops" ; then
        ERR_CODE=3
    fi

    ERR_MSG+="`$CEPH health detail`"
    _health_fail_log
}

_health_ceph_mon_auto_repair()
{
    if [ "$ERR_CODE" == "1" ] ; then # msgr2 not enabled
        $HEX_SDK ceph_mon_msgr2_enable
    elif [ "$ERR_CODE" == "2" ] ; then # not all online
        for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
            if ! echo $online | grep -q $node ; then
                remote_systemd_restart $node ceph-mon@$node
            fi
        done
    fi
}

health_ceph_mon_repair()
{
    local stats=$($CEPH status -f json)
    local online=$(echo $stats | jq -r .quorum_names[])

    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        if ! echo $online | grep -q $node ; then
            remote_systemd_restart $node ceph-mon@$node
        fi
    done
}

health_ceph_mgr_report()
{
    _health_report ${FUNCNAME[0]}
}

health_ceph_mgr_check()
{
    local active=$($CEPH mgr stat -f json | jq -r .active_name)
    local cnt=0
    local stats=$($CEPH status -f json)
    local total=${#CUBE_NODE_CONTROL_HOSTNAMES[@]}
    local standbys=$(echo $stats | jq -r .mgrmap.num_standbys)
    local MEM=$($HEX_SDK remote_run $active "ps aux | tr -s ' ' | grep \"^ceph \$(pgrep ceph-mgr)\" | cut -d' ' -f4 | cut -d '.' -f1")

    if [ "$total" -gt 1 ] ; then        # ha
        let "online = $standbys + 1"
    else
        if [ "x$active" = "x" ] ; then
            online=0
        else
            online=1
        fi
    fi
    ERR_LOG="journalctl -n $ERR_LOGSIZE -u ceph-mon@$HOSTNAME"
    if [ "$total" != "$online" ] ; then
        ERR_CODE=1
    elif echo $stats | jq -r .health | grep -q "Module 'devicehealth' has failed: table Device already exists" ; then
        ERR_CODE=4
    elif [ ${MEM:-1} -gt 10 ] ; then
        ERR_CODE=6
    else
        # the dashboard listens on the active mgr's management address only (ceph_dashboard_bind)
        local addr=$(echo "$CUBE_NODE_CONTROL_JSON" | jq -r --arg h "$active" '.[] | select(.hostname == $h) | .ip.management')
        if grep -q "ha = false" $SETTINGS_TXT ; then
            timeout 5 curl -I -k https://${addr}:7443/ceph/ 2>/dev/null | grep -q "200 OK" || ERR_CODE=5
        else
            timeout 5 curl -I -k https://${addr}:7442/ceph/ 2>/dev/null | grep -q "200 OK" || ERR_CODE=5
        fi
    fi

    ERR_MSG+="`$CEPH health detail`"
    _health_fail_log
}

_health_ceph_mgr_auto_repair()
{
    if [ "$ERR_CODE" == "1" ] ; then
        cmd -c "systemctl reset-failed ; systemctl restart ceph-mgr@\$HOSTNAME"
    elif [ "$ERR_CODE" == "4" ] ; then
        cmd -c "systemctl stop ceph-mgr@\$HOSTNAME && sleep 5"
        $CEPH osd pool rename .mgr .mgr-old
        cmd -c "systemctl start ceph-mgr@\$HOSTNAME"
        $CEPH osd pool delete .mgr-old .mgr-old --yes-i-really-really-mean-it
    elif [ "$ERR_CODE" == "5" ] ; then
        $CEPH mgr module disable dashboard
        $CEPH mgr module enable dashboard
    elif [ "$ERR_CODE" == "6" ] ; then
        $CEPH mgr fail
    fi
}

health_ceph_mgr_repair()
{
    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        remote_run $node $HEX_CFG restart_ceph_mgr
    done
}

health_ceph_mds_report()
{
    _health_report ${FUNCNAME[0]}
}

health_ceph_mds_check()
{
    local stats=$($CEPH status -f json | jq -r .fsmap)
    local total=${#CUBE_NODE_CONTROL_HOSTNAMES[@]}
    local active=$(echo $stats | jq -r .up)
    local standbys=$(echo $stats | jq '.["up:standby"]')
    local hotstandbys=$(echo $stats | jq | grep 'up:standby-replay' | wc -l)
    local num_ctrlnode=${#CUBE_NODE_CONTROL_HOSTNAMES[@]}
    local num_nodes=${#CUBE_NODE_LIST_HOSTNAMES[@]}
    local nfs_dir=$(mktemp -u /tmp/nfs-XXXX)
    mkdir -p $nfs_dir
    if [ -z "$standbys" ] ; then
        standbys=0
    fi
    let "online = $active + $standbys + $hotstandbys"

    # mountpoint is bounded on each node: on a hung cephfs mount its stat waits
    # until killed, and cmd's 600s ssh bound leaves the mux session running it
    if [ "$total" != "$online" ] ; then
        ERR_CODE=1
    elif [ $(cmd -v "timeout -k 5 $SRVSTO mountpoint -- $CEPHFS_STORE_DIR"  | grep "is a mountpoint" | wc -l) -lt $num_nodes ] ; then
        ERR_CODE=2
    elif ! timeout $SRVSTO mount $(shared_ip):/nfs $nfs_dir 2>/dev/null ; then
        timeout $SRVSTO umount -l $nfs_dir/ 2>/dev/null || true
        ERR_CODE=3
    elif ! touch $nfs_dir/.alive >/dev/null 2>&1 ; then
        ERR_CODE=4
    elif [ $(cmd -cv "systemctl show -p SubState nfs-ganesha" | grep running| wc -l) -lt $num_ctrlnode ] ; then
        ERR_CODE=5
    fi

    rm -f $nfs_dir/.alive
    timeout $SRVSTO umount -l $nfs_dir/ 2>/dev/null || true
    rmdir $nfs_dir

    ERR_MSG+="`$CEPH health detail`"
    ERR_LOG+="$CEPH fs status"
    _health_fail_log
}

_health_ceph_mds_auto_repair()
{
    if [ "$ERR_CODE" == "1" ] ; then
        cmd -c "systemctl reset-failed ; systemctl restart ceph-mds@\$HOSTNAME"
    elif [ "$ERR_CODE" == "2" ] ; then
        cmd $HEX_SDK ceph_mount_cephfs
    elif [ "$ERR_CODE" == "3" -o "$ERR_CODE" == "4" -o "$ERR_CODE" == "5" ] ; then
        # restore grace-DB membership first: ganesha exits fatally without it, so
        # a bare restart loops forever on that fault
        cmd -c "$HEX_SDK ceph_ganesha_grace_join ; systemctl restart nfs-ganesha"
    fi
}

health_ceph_mds_repair()
{
    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        remote_run $node "systemctl reset-failed"
        remote_run $node $HEX_CFG restart_ceph_mds
    done

    for i in {1..10}; do
        sleep 1
        $CEPH fs status | grep -q active && break
    done

    cmd "$HEX_SDK ceph_mount_cephfs"
    cmd -c "systemctl restart nfs-ganesha"
    $HEX_SDK git_init
}

health_ceph_osd_report()
{
    _health_report ${FUNCNAME[0]}
}

health_ceph_osd_check()
{
    local stats=$($CEPH status -f json)
    local total=$(echo $stats | jq -r .osdmap.num_osds)
    local uposd=$(echo $stats | jq -r .osdmap.num_up_osds)
    local inosd=$(echo $stats | jq -r .osdmap.num_in_osds)
    local damaged="$($HEX_SDK ceph_osd_damaged_list 2>/dev/null)"

    if cmd "$HEX_SDK ceph_osd_list" | sort -t. -n -k2 | egrep -q "warning|fail" ; then
        # device hardware fault -- always a fault, even mid-recovery
        ERR_CODE=3
        ERR_LOG="dmesg | grep -i -e fail -e error"
    elif [ -n "$damaged" ] ; then
        # on-disk state damaged while the data device is still present; ceph can
        # report this host healthy after marking the OSD out (cubecos#1284)
        ERR_CODE=4
        ERR_MSG+="$damaged\n"
    elif [ "$total" != "$uposd" ] ; then
        # OSDs still rejoining -- only a fault if data is unavailable
        _ceph_blocking_health "$stats" && ERR_CODE=1
    elif [ "$total" != "$inosd" ] ; then
        _ceph_blocking_health "$stats" && ERR_CODE=2
    fi

    ERR_MSG+="`$CEPH health detail`"
    _health_fail_log
}

health_ceph_osd_repair()
{
    if [ $($CEPH osd tree down | grep host | awk '{print $4}' | sort -u | wc -l) -eq 0 ] ; then
        return 0
    fi

    readarray osd_array <<<"$($CEPH osd tree | awk '/ down /{print $1}' | sort)"
    declare -p osd_array > /dev/null
    for osd_entry in "${osd_array[@]}" ; do
        local osd=$(echo $osd_entry | head -c -1)
        local host=$($HEX_SDK ceph_get_host_by_id $osd)

        # A down OSD whose metadata dir isn't mounted will fail the same way on
        # every restart ("missing 'type' file"), so restarting it is not a
        # repair -- it is a loop. Remount just this OSD first; if that cannot be
        # done safely, report and leave it alone rather than churn (cubecos#1284).
        if ! remote_run $host "test -f /var/lib/ceph/osd/ceph-$osd/type" ; then
            if ! remote_run $host "$HEX_SDK ceph_osd_remount_one $osd" ; then
                log_error "health_ceph_osd_repair: osd.$osd on $host cannot be remounted safely; leaving it down for inspection"
                continue
            fi
        fi
        remote_run $host "timeout $SRVLTO $HEX_SDK ceph_osd_restart $osd"
    done
}

health_ceph_rgw_report()
{
    _health_report ${FUNCNAME[0]}
}

health_ceph_rgw_check()
{
    local total=${#CUBE_NODE_CONTROL_HOSTNAMES[@]}
    local online=$($CEPH -s | awk '/rgw:/{print $2}')
    if [ "$total" != "$online" ] ; then
        ERR_CODE=1
    fi

    ERR_LOG="journalctl -n $ERR_LOGSIZE -u ceph-radosgw@rgw.$HOSTNAME"
    ERR_MSG+="$online/$total rgw are online\n"
    _health_fail_log
}

health_ceph_rgw_repair()
{
    local online=$($CEPH -s -f json | jq -r .servicemap.services.rgw.daemons[] | jq -r .metadata.hostname)

    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        if ! echo "$online" | grep -q $node ; then
            remote_run $node $HEX_CFG restart_ceph_rgw
        fi
    done
}

health_rbd_target_report()
{
    _health_report ${FUNCNAME[0]}
}

health_rbd_target_check()
{
    # FIXME: ceph-iscsi for el9/python3.9 is not yet available (Latest is ceph-iscsi 3.6-2 el8 which depends on python3.6)
    if [[ $(python3 --version) =~ 3.9 ]] ; then
        ERR_CODE=0
    else
        for node in "${CUBE_NODE_LIST_HOSTNAMES[@]}" ; do
            local osd_count=$($CEPH osd status 2>/dev/nul | grep " $node " | wc -l)
            if [ "$osd_count" != "0" ] ; then
                if ! is_remote_running $node rbd-target-api ; then
                    ERR_CODE=1
                    ERR_MSG+="rbd-target-api on $node is not running.\n"
                elif ! is_remote_running $node rbd-target-gw ; then
                    ERR_CODE=2
                    ERR_MSG+="rbd-target-gw on $node is not running.\n"
                fi
            fi
        done
    fi

    _health_fail_log
}

health_rbd_target_repair()
{
    for node in "${CUBE_NODE_LIST_HOSTNAMES[@]}" ; do
        local osd_count=$($CEPH osd status 2>/dev/nul | grep " $node " | wc -l)
        if [ "$osd_count" != "0" ] ; then
            if ! is_remote_running $node rbd-target-api ; then
                remote_systemd_restart $node rbd-target-api
            elif ! is_remote_running $node rbd-target-gw ; then
                remote_systemd_restart $node rbd-target-gw
            fi
        fi
    done
}

# --- FC (external storage) link health ---------------------------------------
# Fail-safe: FC external storage is optional. The cluster-level check gates on a
# cinder FC backend being configured (iSCSI/NFS/none -> na); each node then self-
# gates on having FC HBAs with FC paths / reachable FC targets. A node with an
# idle FC HBA, or a cluster whose external storage is not FC, stays healthy (0).
#
# Return-code contract (the function's shell return status IS the error code the
# CLI/UI show -- looked up in errcodes; same values for _status per-node and for
# the aggregate _check which returns the worst code across nodes; 2>3>4>1>0):
#   0  ok (healthy) OR n/a  -- all paths active; or FC not applicable here
#                             (no FC backend / no HBA / no LUNs while link up)
#   1  path redundancy degraded -- a path failed, each map keeps >=1 active path
#   2  path group down          -- map with 0 active paths / all paths down /
#                                  SAN unreachable (targets dropped)
#   3  multipathd not running    -- daemon down while FC is in use
#   4  link errors / flapping    -- HBA error counters climbing between polls
# _repair / _node_repair are actions (return 0 on completion); the framework then
# re-runs _check and that return code decides FIXED vs FAIL.
FC_ERR_STATE=/run/fc_link_err       # per-host error-counter baseline for flap detection

# control + compute nodes (unique) -- where external FC LUNs attach
_fc_link_nodes()
{
    printf '%s\n' "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" "${CUBE_NODE_COMPUTE_HOSTNAMES[@]}" \
        | awk 'NF && !seen[$0]++'
}

# Scan health_fc_link_status on all control/compute nodes IN PARALLEL (bounded
# pool) and emit "<node>\t<code>|<msg>" per line. Serial ssh fan-out is O(N)*~1.6s
# and does not scale to hundreds of nodes; this makes it ~O(N/pool). A short file
# cache lets check + report (same run) share one scan -- one fan-out, one sample.
FC_SCAN_CACHE=/run/fc_link_scan.cache
FC_SCAN_POOL=${FC_SCAN_POOL:-32}
FC_SCAN_TTL=10
_fc_scan_all()
{
    if [ -f "$FC_SCAN_CACHE" ] && \
       [ $(( $(date +%s) - $(stat -c %Y "$FC_SCAN_CACHE" 2>/dev/null || echo 0) )) -lt $FC_SCAN_TTL ] ; then
        cat "$FC_SCAN_CACHE" ; return
    fi
    local node tmp running=0
    tmp="$(mktemp -d /tmp/fcscan.XXXXXX)" || return 1
    for node in $(_fc_link_nodes) ; do
        # sliding-window pool: cap concurrent ssh scans at FC_SCAN_POOL
        if [ "$running" -ge "$FC_SCAN_POOL" ] ; then
            wait -n
            running=$(( running - 1 ))
        fi
        { printf '%s\t%s\n' "$node" "$(remote_run "$node" "$HEX_SDK health_fc_link_status" 2>/dev/null)" \
            > "$tmp/$node" ; } &
        running=$(( running + 1 ))
    done
    wait
    cat "$tmp"/* 2>/dev/null > "${FC_SCAN_CACHE}.$$" && mv -f "${FC_SCAN_CACHE}.$$" "$FC_SCAN_CACHE"
    rm -rf "$tmp"
    cat "$FC_SCAN_CACHE" 2>/dev/null
}

# True if cinder has an FC (Fibre Channel) external backend configured. FC driver
# classes end in *FCDriver / contain FibreChannel; drivers that pick transport at
# runtime use storage_protocol = FC. iSCSI/NFS backends match neither -> the FC
# check stays na for them. Run on the active control (where backend confs live).
health_fc_backend_configured()
{
    local f
    for f in /etc/cinder/backends/*.conf ; do
        [ -e "$f" ] || continue
        grep -iqE '^[[:space:]]*volume_driver[[:space:]]*=.*(fcdriver|fibre[_]?channel)' "$f" && return 0
        grep -iqE '^[[:space:]]*storage_protocol[[:space:]]*=[[:space:]]*fc([[:space:]]|$)' "$f" && return 0
    done
    return 1
}

_fc_hosts_present()
{
    local h
    for h in /sys/class/fc_host/host* ; do
        [ -e "$h" ] && return 0
    done
    return 1
}

# Per-node detector. Prints "<code>|<msg>" and returns <code>.
#   0 healthy/na  1 redundancy degraded  2 path group down  3 multipathd down
#   4 link errors/flapping
# "FC in use here" is decided from live state -- mapped FC paths and/or reachable
# FCP target ports -- with no persistent marker, so it is correct after reboot
# and never false-positives a node that has no FC LUN currently attached.
health_fc_link_status()
{
    _fc_hosts_present || { echo "0|no FC HBA installed" ; return 0 ; }   # A0 advisory

    local mpd=up
    systemctl is-active multipathd >/dev/null 2>&1 || mpd=down

    # FC target reachability (independent of multipathd): a zoned + up link shows
    # its array ports as Online "FCP Target" rports even with zero LUNs mapped.
    local r rst rroles online_targets=0 dropped=0
    for r in /sys/class/fc_remote_ports/rport-* ; do
        [ -e "$r/port_state" ] || continue
        rst="$(cat "$r/port_state" 2>/dev/null)"
        rroles="$(cat "$r/roles" 2>/dev/null)"
        case "$rst" in
            Online)                          [[ "$rroles" == *Target* ]] && online_targets=$((online_targets+1)) ;;
            Blocked|"Not Present"|Marginal)  dropped=$((dropped+1)) ;;
        esac
    done

    if [ "$mpd" = "down" ] ; then
        if [ "$online_targets" -ge 1 ] || [ "$dropped" -ge 1 ] ; then
            echo "3|multipathd inactive" ; return 3
        fi
        echo "0|" ; return 0                                       # no FC storage here -> na
    fi

    local fchosts=" $(for h in /sys/class/fc_host/host* ; do [ -e "$h" ] && echo -n "${h##*/host} " ; done)"
    local total=0 active=0 failed=0 orphan=0 map hcil dmst devst wwpn host
    local -A map_total map_active
    local usedhosts=" " paths
    # skip header; keep rows whose 2nd field is a real H:C:T:L
    paths="$(/usr/sbin/multipathd show paths format '%m %i %t %o %r' 2>/dev/null \
             | awk '$2 ~ /^[0-9]+:[0-9]+:[0-9]+:[0-9]+$/')"
    while read -r map hcil dmst devst wwpn ; do
        [ -n "$hcil" ] || continue
        host="${hcil%%:*}"
        case "$fchosts" in *" $host "*) ;; *) continue ;; esac    # FC hosts only
        [ "$wwpn" = "[undef]" ] && continue                        # no live FC target
        total=$((total+1))
        case "$usedhosts" in *" $host "*) ;; *) usedhosts="$usedhosts$host " ;; esac
        if [ "$map" = "[orphan]" ] || [ "$dmst" = "undef" ] ; then
            orphan=$((orphan+1))
        elif [ "$dmst" = "active" ] ; then
            active=$((active+1))
            map_active[$map]=$(( ${map_active[$map]:-0}+1 )) ; map_total[$map]=$(( ${map_total[$map]:-0}+1 ))
        else
            failed=$((failed+1)) ; map_total[$map]=$(( ${map_total[$map]:-0}+1 ))
        fi
    done <<< "$paths"

    # Port link state + flap detection via error-counter deltas (non-blocking;
    # the ~15s check cadence is the sampling window). The flap loop covers ALL
    # FC ports -- a flapping port whose paths are already gone still climbs its
    # counters -- while downhosts only flags ports that currently carry paths.
    local n st downhosts="" flaphosts="" newstate="" now prev pts plf plsig plos
    local vlf vlsig vlos lf lsig los dlf dlsig dlos elapsed
    now="$(date +%s)"
    for h in /sys/class/fc_host/host* ; do
        n="${h##*/host}"
        st="$(cat "$h/port_state" 2>/dev/null)"
        case "$usedhosts" in *" $n "*) [ "$st" = "Online" ] || downhosts="$downhosts host$n:$st" ;; esac
        vlf="$(cat "$h/statistics/link_failure_count" 2>/dev/null)"
        vlsig="$(cat "$h/statistics/loss_of_signal_count" 2>/dev/null)"
        vlos="$(cat "$h/statistics/loss_of_sync_count" 2>/dev/null)"
        lf=$(( ${vlf:-0} )) ; lsig=$(( ${vlsig:-0} )) ; los=$(( ${vlos:-0} ))    # 0x.. hex ok
        prev="$(grep "^$n " "$FC_ERR_STATE" 2>/dev/null)"
        if [ -n "$prev" ] ; then
            pts=$(echo "$prev" | awk '{print $2}') ; plf=$(echo "$prev" | awk '{print $3}')
            plsig=$(echo "$prev" | awk '{print $4}') ; plos=$(echo "$prev" | awk '{print $5}')
            elapsed=$(( now - pts ))
            if [ "$elapsed" -ge 5 ] && [ "$elapsed" -le 300 ] ; then
                dlf=$(( lf - plf )) ; dlsig=$(( lsig - plsig )) ; dlos=$(( los - plos ))
                if [ "$dlf" -ge 1 ] || [ "$dlsig" -ge 1 ] || [ "$dlos" -ge 5 ] ; then
                    flaphosts="$flaphosts host$n(Δlinkfail=$dlf,Δloss_sig=$dlsig,Δloss_sync=$dlos/${elapsed}s)"
                fi
                newstate="$newstate$n $now $lf $lsig $los"$'\n'
            else
                newstate="$newstate$prev"$'\n'                 # keep baseline if window off
            fi
        else
            newstate="$newstate$n $now $lf $lsig $los"$'\n'    # first sample: baseline only
        fi
    done
    printf '%s' "$newstate" > "$FC_ERR_STATE" 2>/dev/null

    # No FC LUN mapped here: tell "SAN reachable, just no LUNs" (na) apart from
    # "SAN unreachable" (outage) using target reachability -- not a stale marker.
    if [ "$total" -eq 0 ] ; then
        if [ "$online_targets" -ge 1 ] ; then
            [ -n "$flaphosts" ] && { echo "4|FC link errors/flapping:$flaphosts" ; return 4 ; }
            echo "0|" ; return 0
        elif [ "$dropped" -ge 1 ] ; then
            echo "2|FC storage unreachable (no online target; $dropped port(s) down)${flaphosts:+; flapping:$flaphosts}" ; return 2
        fi
        # A1: HBA present but not connected to any FC target -- advisory, not a fault
        echo "0|FC HBA present but no reachable FC target (check cabling/zoning)" ; return 0
    fi

    # any map with zero active paths?
    local m downmap=""
    for m in "${!map_total[@]}" ; do
        [ "${map_active[$m]:-0}" -eq 0 ] && downmap="$downmap $m"
    done

    local code=0 msg=""
    if [ "$active" -eq 0 ] ; then
        code=2 ; msg="no active FC path (total=$total failed=$failed orphan=$orphan)${downhosts:+; ports:$downhosts}${flaphosts:+; flapping:$flaphosts}"
    elif [ -n "$downmap" ] ; then
        code=2 ; msg="FC map(s) with no active path:$downmap${flaphosts:+; flapping:$flaphosts}"
    elif [ -n "$flaphosts" ] ; then
        code=4 ; msg="FC link errors/flapping:$flaphosts${downhosts:+; ports:$downhosts}"
    elif [ "$failed" -gt 0 ] || [ "$orphan" -gt 0 ] || [ -n "$downhosts" ] ; then
        code=1 ; msg="FC redundancy degraded (active=$active failed=$failed orphan=$orphan)${downhosts:+; ports:$downhosts}"
    fi
    echo "$code|$msg" ; return $code
}

# Per-node human-readable diagnostics (ports, error counters, maps).
health_fc_link_detail()
{
    _fc_hosts_present || { echo "  [$HOSTNAME] no FC HBA" ; return 0 ; }
    echo "  [$HOSTNAME]"
    local h n
    for h in /sys/class/fc_host/host* ; do
        n="${h##*/host}"
        printf "    fc_host%s  port=%s  state=%s  speed=%s\n" "$n" \
            "$(cat "$h/port_name" 2>/dev/null)" "$(cat "$h/port_state" 2>/dev/null)" "$(cat "$h/speed" 2>/dev/null)"
        local c v
        for c in link_failure_count loss_of_sync_count loss_of_signal_count invalid_tx_word_count invalid_crc_count ; do
            v="$(cat "$h/statistics/$c" 2>/dev/null)"
            [ -n "$v" ] && printf "        %-22s %s\n" "$c" "$v"
        done
    done
    echo "    -- multipath maps (non-active paths flagged) --"
    /usr/sbin/multipathd show paths format '%m %i %t %o %r' 2>/dev/null \
        | awk '$2 ~ /^[0-9]+:/ && $5 != "[undef]" && $3 != "active" {print "      "$0}'
}

health_fc_link_report()
{
    # Machine formats: emit the standard structured status only.
    case "$FORMAT" in
        json|shell|line|none) _health_report ${FUNCNAME[0]} ; return ;;
    esac

    # Human format: one self-drawn box -- per-node rows + a summary row, in a
    # single consistent style -- with per-node detail as footnotes below.
    local -a rn=() rc=() rd=() rm=()
    local -A rank=( [0]=0 [1]=1 [4]=2 [3]=3 [2]=4 )
    local agg=0 node rest code desc msg i

    if _hex_function_ret remote_run "$(shared_id)" "${HEX_SDK} health_fc_backend_configured" ; then
        while IFS=$'\t' read -r node rest ; do          # one parallel scan (cached)
            [ -n "$node" ] || continue
            code="${rest%%|*}" ; msg="${rest#*|}"
            if [[ "$code" =~ ^[0-9]+$ ]] ; then
                desc="$(health_errcode_lookup fc_link "$code")"
                [ "${rank[$code]:-0}" -gt "${rank[$agg]:-0}" ] && agg="$code"
            else
                code="-" ; desc="node unreachable" ; msg=""
            fi
            rn+=("$node") ; rc+=("$code") ; rd+=("$desc") ; rm+=("$msg")
        done <<< "$(_fc_scan_all)"
    fi
    local aggdesc ; aggdesc="$(health_errcode_lookup fc_link "$agg")"

    # column widths (node fits "(summary)"; description fits longest desc)
    local nw=9 dw=11
    for i in "${!rn[@]}" ; do
        [ "${#rn[i]}" -gt "$nw" ] && nw="${#rn[i]}"
        [ "${#rd[i]}" -gt "$dw" ] && dw="${#rd[i]}"
    done
    [ "${#aggdesc}" -gt "$dw" ] && dw="${#aggdesc}"
    [ "${#rn[@]}" -eq 0 ] && dw=19          # fit "n/a (no FC backend)"

    local bar
    bar="+$(printf '%*s' $((nw+2)) '' | tr ' ' -)+------+$(printf '%*s' $((dw+2)) '' | tr ' ' -)+"
    echo "$bar"
    printf "| %-*s | %4s | %-*s |\n" "$nw" "node" "code" "$dw" "description"
    echo "$bar"
    if [ "${#rn[@]}" -eq 0 ] ; then
        printf "| %-*s | %4s | %-*s |\n" "$nw" "-" "-" "$dw" "n/a (no FC backend)"
    else
        for i in "${!rn[@]}" ; do
            printf "| %-*s | %4s | %-*s |\n" "$nw" "${rn[i]}" "${rc[i]}" "$dw" "${rd[i]}"
        done
    fi
    echo "$bar"
    printf "| %-*s | %4s | %-*s |\n" "$nw" "(summary)" "$agg" "$dw" "$aggdesc"
    echo "$bar"

    # per-node detail footnotes (faults + A0/A1 advisories)
    local shown=0
    for i in "${!rn[@]}" ; do
        if { [ "${rc[i]}" != "0" ] && [ "${rc[i]}" != "-" ] ; } || [ -n "${rm[i]}" ] ; then
            [ "$shown" = 0 ] && { echo ; echo "detail:" ; shown=1 ; }
            printf "  %-*s  %s\n" "$nw" "${rn[i]}" "${rm[i]:-${rd[i]}}"
        fi
    done

    if [ "$VERBOSE" = "1" ] ; then
        echo ; echo "per-port detail:"
        local dnode
        for dnode in $(_fc_link_nodes) ; do
            remote_run $dnode "$HEX_SDK health_fc_link_detail" 2>/dev/null
        done
    fi
}

health_fc_link_check()
{
    # fail-safe: only evaluate when cinder has an FC external backend configured
    # (iSCSI/NFS external storage, or none, leaves fc_link na even with FC HBAs)
    if ! _hex_function_ret remote_run "$(shared_id)" "${HEX_SDK} health_fc_backend_configured" ; then
        ERR_CODE=0
        _health_fail_log
        return
    fi

    local -A rank=( [0]=0 [1]=1 [4]=2 [3]=3 [2]=4 )
    local bestrank=0 node rest code
    local log=/var/log/fc_link_last.log ; : > "$log"
    while IFS=$'\t' read -r node rest ; do             # one parallel scan (cached)
        [ -n "$node" ] || continue
        code="${rest%%|*}"
        [[ "$code" =~ ^[0-9]+$ ]] || code=0            # unreachable/garbled -> skip (fail-safe)
        printf '%s: %s\n' "$node" "$rest" >> "$log"
        if [ "$code" -gt 0 ] ; then
            ERR_MSG+="$node: ${rest#*|}\n"
            [ "${rank[$code]:-0}" -gt "$bestrank" ] && { bestrank="${rank[$code]}" ; ERR_CODE=$code ; }
        fi
    done <<< "$(_fc_scan_all)"

    # ERR_LOG is a cheap local file (tailed on failure), NOT another fan-out.
    [ "$ERR_CODE" = "0" ] || ERR_LOG="$log"
    _health_fail_log      # fires _health_fc_link_auto_repair for fixable codes
}

# affected control/compute nodes -- emits "<node> <code>" for code > 0 (uses the
# shared parallel scan, so it's cheap when called right after the check).
_fc_affected_nodes()
{
    local node rest code
    while IFS=$'\t' read -r node rest ; do
        [ -n "$node" ] || continue
        code="${rest%%|*}"
        [[ "$code" =~ ^[0-9]+$ ]] && [ "$code" -gt 0 ] && echo "$node $code"
    done <<< "$(_fc_scan_all)"
}

# per-node recovery. arg1: gentle|full
health_fc_link_node_repair()
{
    local mode="${1:-gentle}"
    systemctl is-active multipathd >/dev/null 2>&1 || Quiet -n systemctl restart multipathd  # code 3
    Quiet -n /usr/sbin/multipathd reconfigure
    Quiet -n /usr/sbin/multipath -r
    if [ "$mode" = "full" ] ; then
        local h st
        # non-disruptive SCSI rescan (pick up returned LUNs)
        for h in /sys/class/scsi_host/host* ; do
            [ -w "$h/scan" ] && echo "- - -" > "$h/scan" 2>/dev/null
        done
        # force re-login only on ports already down (no healthy I/O to disrupt)
        for h in /sys/class/fc_host/host* ; do
            st="$(cat "$h/port_state" 2>/dev/null)"
            [ "$st" = "Linkdown" ] && [ -w "$h/issue_lip" ] && echo 1 > "$h/issue_lip" 2>/dev/null
        done
        sleep 5
        Quiet -n /usr/sbin/multipath -r
    fi
}

# Auto-repair -- fired from within the check by _health_fail_log when the check
# returns nonzero. Acts ONLY on FIXABLE codes: 1 degraded / 2 path down (reinstate
# returned paths) and 3 multipathd down (restart it). Code 4 (flapping / physical
# link errors) is not software-repairable, so it is deliberately skipped and left
# to surface for hardware attention.
_health_fc_link_auto_repair()
{
    local node code
    while read -r node code ; do
        [ -n "$node" ] || continue
        case "$code" in
            1|2|3) remote_run $node "$HEX_SDK health_fc_link_node_repair gentle" ;;
        esac
    done <<< "$(_fc_affected_nodes)"
}

# Manual repair (cluster check_repair). Same fixable-code gating, but aggressive
# (adds SCSI rescan + issue_lip on down ports). Code 4 stays hardware-only.
health_fc_link_repair()
{
    local node code
    while read -r node code ; do
        [ -n "$node" ] || continue
        case "$code" in
            1|2|3) remote_run $node "$HEX_SDK health_fc_link_node_repair full" ;;
        esac
    done <<< "$(_fc_affected_nodes)"
}

health_nova_report()
{
    [ "$VERBOSE" != "1" ] || $OPENSTACK compute service list
    _health_report ${FUNCNAME[0]}
}

health_nova_check()
{
    # No stale_api_check_repair for nova-api any more: it reads a backed-up accept queue
    # as a hung eventlet server, but under uWSGI a worker takes one request at a time, so
    # a queue on 8774 can be requests waiting their turn, and kill -9 would drop them

    local service_stats="$($OPENSTACK compute service list -f value -c Binary -c Host -c Status -c State 2>/dev/null)"
    local scheduler_up=$(echo "$service_stats" | grep scheduler | grep -i enabled | grep -i up | wc -l )
    local scheduler_down=$(echo "$service_stats" | grep scheduler | grep -i enabled | grep -i down | wc -l )
    local conductor_up=$(echo "$service_stats" | grep conductor | grep -i enabled | grep -i up | wc -l )
    local conductor_down=$(echo "$service_stats" | grep conductor | grep -i enabled | grep -i down | wc -l )
    local compute_up=$(echo "$service_stats" | grep compute | grep -v ironic | grep -i enabled | grep -i up | wc -l )
    local compute_down=$(echo "$service_stats" | grep compute | grep -v ironic | grep -i enabled | grep -i down | wc -l )

    if ! _health_api_reachable nova ; then
        ERR_CODE=1
        ERR_LOG="journalctl -n $ERR_LOGSIZE -u openstack-nova-api"
    elif [ -z "$service_stats" ] ; then
        ERR_CODE=2
        ERR_LOG="journalctl -n $ERR_LOGSIZE -u openstack-nova-api"
    elif [ "$scheduler_up" == "0" -o "$scheduler_down" != "0" ] ; then
        ERR_CODE=3      
        ERR_LOG="journalctl -n $ERR_LOGSIZE -u openstack-nova-scheduler"
    elif [ "$conductor_up" == "0" -o "$conductor_down" != "0" ] ; then
        ERR_CODE=4
        ERR_LOG="journalctl -n $ERR_LOGSIZE -u openstack-nova-conductor"
    elif [ "$compute_up" == "0" -o "$compute_down" != "0" ] ; then
        ERR_CODE=5
        ERR_LOG="journalctl -n $ERR_LOGSIZE -u openstack-nova-compute"
    fi

    ERR_MSG+="$service_stats\n"
    _health_fail_log
}

_health_nova_auto_repair()
{
    if [ "$ERR_CODE" != "0" ] ; then
        readarray entry_array <<<"$(echo -e "$ERR_MSG" | awk '/enabled.*down/{print $1" "$2}' | sort)"
        declare -p entry_array > /dev/null
        for entry in "${entry_array[@]}" ; do
            local srv=$(echo $entry | awk '{print $1}')
            local host=$(echo $entry | awk '{print $2}')
            local moving
            if [ -n "$host" ] ; then
                # restarted while nova records a migrating VM, nova-compute can start a second
                # copy of it (resume_guests_state_on_host_boot)
                if [ "$srv" == "nova-compute" ] ; then
                    moving=$($OPENSTACK server list --all-projects --status MIGRATING -f value -c ID 2>/dev/null) || moving="unknown"
                    if [ -n "$moving" ] ; then
                        echo "$srv on $host not restarted: migrating VMs:" $moving >> /var/log/health_nova_error.log
                        continue
                    fi
                fi
                remote_systemd_restart $host openstack-$srv
            fi
        done
    fi
}

health_nova_repair()
{
    cmd $HEX_CFG restart_nova
}

health_ironic_report()
{
    _health_report ${FUNCNAME[0]}
}

health_ironic_check()
{
    source $HEX_TUN $SETTINGS_TXT ironic.enabled
    source $HEX_TUN $SETTINGS_TXT ironic.deploy.server
    if [ "x$T_ironic_enabled" = "xtrue" ] ; then
        stale_api_check_repair openstack-ironic-api 6385 ironic-api ironic-api

        local service_stats="$($OPENSTACK compute service list -f value -c Binary -c Host -c Status -c State 2>/dev/null)"
        local ironic_up=$(echo "$service_stats" | grep compute | grep ironic | grep -i enabled | grep -i up | wc -l )
        local ironic_down=$(echo "$service_stats" | grep compute | grep ironic | grep -i enabled | grep -i down | wc -l )
        if [ -z "$service_stats" ] ; then
            ERR_CODE=1
            ERR_LOG="journalctl -n $ERR_LOGSIZE -u openstack-nova-compute"
        elif [ "$ironic_up" == "0" -o "$ironic_down" != "0" ] ; then
            ERR_CODE=2
            ERR_LOG="journalctl -n $ERR_LOGSIZE -u openstack-nova-compute"
        else
            for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
                if ! is_remote_running $node openstack-ironic-api ; then
                    ERR_CODE=3
                    ERR_LOG="journalctl -n $ERR_LOGSIZE -u openstack-ironic-api"
                elif ! is_remote_running $node openstack-ironic-conductor ; then
                    ERR_CODE=4
                    ERR_LOG="journalctl -n $ERR_LOGSIZE -u openstack-ironic-conductor"
                elif [ "x$T_ironic_deploy_server" = "xtrue" ] && ! is_remote_running $node openstack-ironic-pxe-filter ; then
                    ERR_CODE=5
                    ERR_LOG="journalctl -n $ERR_LOGSIZE -u openstack-ironic-pxe-filter"
                fi
            done
        fi

        ERR_MSG+="$service_stats\n"
    fi

    _health_fail_log
}

_health_ironic_auto_repair()
{
    if [ "$ERR_CODE" != "0" ] ; then
        for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
            if ! is_remote_running $node openstack-ironic-api ; then
                remote_systemd_restart $node openstack-ironic-api
            elif ! is_remote_running $node openstack-ironic-conductor ; then
                remote_systemd_restart $node openstack-ironic-conductor
            elif [ "x$T_ironic_deploy_server" = "xtrue" ] && ! is_remote_running $node openstack-ironic-pxe-filter ; then
                remote_systemd_restart $node openstack-ironic-pxe-filter
            fi
        done

        readarray entry_array <<<"$(echo -e "$ERR_MSG" | awk '/ironic.*enabled.*down/{print $1" "$2}' | sort)"
        declare -p entry_array > /dev/null
        for entry in "${entry_array[@]}" ; do
            local srv=$(echo $entry | awk '{print $1}')
            local host=$(echo $entry | awk '{print $2}' | awk -F'-' '{print $1}' | tr -d '\n')
            if [ -n "$host" ] ; then
                remote_systemd_restart $host openstack-$srv
            fi
        done
    fi
}

health_ironic_repair()
{
    cmd $HEX_CFG restart_ironic
}

health_cyborg_report()
{
    ERR_MSG+="Accelerator:\n"
    ERR_MSG+="`$OPENSTACK accelerator device list 2>/dev/null`\n"
    ERR_MSG+="GPU Resource Provider:\n"
    ERR_MSG+="`$OPENSTACK resource provider list -c uuid -c name --resource PGPU=1 2>/dev/null`\n"
    ERR_MSG+="Accelerator Request:\n"
    ERR_MSG+="`$OPENSTACK accelerator arq list 2>/dev/null`\n"
    ERR_MSG+="Accelerator Device Profile:\n"
    ERR_MSG+="`$OPENSTACK accelerator device profile list 2>/dev/null`\n"
    _health_report ${FUNCNAME[0]}
}

health_cyborg_check()
{
    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        if ! is_remote_running $node cyborg-api ; then
            ERR_MSG+="cyborg-api on $node is not running\n"
            ERR_LOG="journalctl -n $ERR_LOGSIZE -u cyborg-api"
            ERR_CODE=3 && break
        elif ! is_remote_running $node cyborg-conductor ; then
            ERR_MSG+="cyborg-conductor on $node is not running\n"
            ERR_LOG="journalctl -n $ERR_LOGSIZE -u cyborg-conductor"
            ERR_CODE=4 && break
        fi
    done

    for node in "${CUBE_NODE_COMPUTE_HOSTNAMES[@]}" ; do
        if ! is_remote_running $node cyborg-agent ; then
            ERR_MSG+="cyborg-agent on $node is not running\n"
            ERR_LOG="journalctl -n $ERR_LOGSIZE -u cyborg-agent"
            ERR_CODE=5 && break
        fi
    done

    _health_fail_log
}

_health_cyborg_auto_repair()
{
    if [ "$ERR_CODE" != "0" ] ; then
        for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
            if ! is_remote_running $node cyborg-api ; then
                remote_systemd_restart $node cyborg-api
            elif ! is_remote_running $node cyborg-conductor ; then
                remote_systemd_restart $node cyborg-conductor
            fi
        done

        for node in "${CUBE_NODE_COMPUTE_HOSTNAMES[@]}" ; do
            if ! is_remote_running $node cyborg-agent ; then
                remote_systemd_restart $node cyborg-agent
            fi
        done
    fi
}

health_cyborg_repair()
{
    cmd $HEX_CFG restart_cyborg
}

health_neutron_report()
{
    _health_report ${FUNCNAME[0]}
}

# "<host> <binary>" for each agent a compute runs (config_neutron.cpp enables these three on
# IsCompute) that has no row in `network agent list -f value -c Binary -c Alive -c Host`.
# Deleting an OVN agent drops its host's whole Chassis; only running agents register again.
_health_neutron_missing_agents()   # <agent list lines> <compute hosts...>
{
    local stats=$1 h b
    shift
    for h in "$@" ; do
        for b in neutron-ovn-metadata-agent neutron-ovn-vpn-agent ovn-controller ; do
            echo "$stats" | awk -v h="$h" -v b="$b" '$1 == h && $3 == b {f=1} END {exit !f}' || echo "$h $b"
        done
    done
}

health_neutron_check()
{
    # No stale_api_check_repair for neutron-server any more, as for nova-api: the API runs
    # under uWSGI, where a queue on 9696 can be requests waiting their turn

    local service_stats="$($OPENSTACK network agent list -f value -c Binary -c Alive -c Host 2>/dev/null)"
    local metadata_up=$(echo "$service_stats" | grep neutron-ovn-metadata-agent | grep -i True | wc -l )
    local metadata_down=$(echo "$service_stats" | grep neutron-ovn-metadata-agent | grep -i False | wc -l )
    local vpn_up=$(echo "$service_stats" | grep neutron-ovn-vpn-agent | grep -i True | wc -l )
    local vpn_down=$(echo "$service_stats" | grep neutron-ovn-vpn-agent | grep -i False | wc -l )
    local control_up=$(echo "$service_stats" | grep ovn-controller | grep -i True | wc -l )
    local control_down=$(echo "$service_stats" | grep ovn-controller | grep -i False | wc -l )

    # A deleted agent has no row, so the counts above can't see it
    NEUTRON_AGENT_MISSING=""
    [ -z "$service_stats" ] || NEUTRON_AGENT_MISSING=$(_health_neutron_missing_agents "$service_stats" "${CUBE_NODE_COMPUTE_HOSTNAMES[@]}")
    # hosts with no metadata row: no sb-cfg to wait on, so restarted without the catching-up grace
    NEUTRON_META_MISSING=$(echo "$NEUTRON_AGENT_MISSING" | awk '$2 == "neutron-ovn-metadata-agent" {print $1}')
    # "<host> <binary>" of the vpn / ovn-controller agents to restart: down rows plus missing ones
    NEUTRON_AGENT_RESTART=$( { echo "$service_stats" | awk 'tolower($2) == "false" && $3 != "neutron-ovn-metadata-agent" {print $1, $3}'
                               echo "$NEUTRON_AGENT_MISSING" | grep -v " neutron-ovn-metadata-agent$" ; } | sed '/^$/d' | sort -u )

    ERR_MSG+="`$OPENSTACK network agent list`\n"
    [ -z "$NEUTRON_AGENT_MISSING" ] || ERR_MSG+="$(echo "$NEUTRON_AGENT_MISSING" | awk '{print $2 " on " $1 " has no agent row"}')\n"
    ERR_LOG="journalctl -n $ERR_LOGSIZE -u neutron-server"
    if _event_records health 1 component=vip | grep -q "vip changed" ; then
        ERR_CODE=1
    elif [ -z "$service_stats" ] ; then
        ERR_CODE=2
    elif _ovn_metadata_stuck_hosts "$service_stats" || [ -n "$NEUTRON_META_MISSING" ] ; then
        # only stuck or missing agents; catching-up ones self-heal (hosts in OVN_META_STUCK)
        ERR_CODE=3
    elif [ "$vpn_up" == "0" -o "$vpn_down" != "0" ] || echo "$NEUTRON_AGENT_MISSING" | grep -q " neutron-ovn-vpn-agent$" ; then
        ERR_CODE=4
    elif [ "$control_up" == "0" -o "$control_down" != "0" ] || echo "$NEUTRON_AGENT_MISSING" | grep -q " ovn-controller$" ; then
        ERR_CODE=5
    fi

    if [ $ERR_CODE -eq 0 ] ; then
        # create a dummy port for e2e test
        net_id=$($OPENSTACK subnet list | awk '/ lb-mgmt-subnet / {print $6}')
        if [ -n "$net_id" ] ; then
            suffix=$(echo $RANDOM | md5sum | head -c 4)
            # No --project: the admin-openrc token is already scoped to admin, and
            # naming the project makes the client look it up as an id first, which
            # keystone logs as ProjectNotFound on every check.
            port_id=$($OPENSTACK port create --device-owner cube:diag --host=$HOSTNAME -c id -f value --network $net_id diag-$HOSTNAME-$suffix 2>/dev/null)
            if [ -n "$port_id" ] ; then
                $OPENSTACK port delete $port_id
            else
                ERR_CODE=6
            fi
        fi
    fi

    if [ $ERR_CODE -eq 0 ] ; then
        OVN_STALE_PORTS="$($HEX_SDK os_neutron_ovn_port_status_stale)"
        if [ -n "$OVN_STALE_PORTS" ] ; then
            ERR_MSG+="ports up in OVN but DOWN in neutron: $(echo $OVN_STALE_PORTS)\n"
            ERR_CODE=7
        fi
    fi

    _health_fail_log
}

_health_neutron_auto_repair()
{
    [ -f /etc/appliance/state/cube_repair_optout ] && return 0
    if [ $ERR_CODE -ne 0 ] ; then
        $OPENSTACK port list -f value -c ID -c Name | grep "diag[-]" | cut -d " " -f1 | xargs -i $OPENSTACK port delete {}
        if [ $ERR_CODE -eq 1 ] ; then
            # $OPENSTACK network agent list -f json -c ID -c Alive | jq -r ".[] | select(.Alive == false).ID" | xargs -i $OPENSTACK network agent delete {}
            cmd -c systemctl restart neutron-server
            # Only on computes that have finished their own bring-up. health_vip_check calls
            # this with no readiness gate (the instance-HA case), so on a cluster power cycle
            # it fires while computes still wait for the controls to bootstrap. There the
            # agent's Requires=openvswitch starts OVS, which takes eth0 into the provider
            # bridge while the management address still sits on eth0: the compute drops off
            # the network, never sees the controls' bootstrap markers, and its OSDs never
            # start. Measured on cube36: both computes cut off from 14:42:56 until a manual
            # re-plumb at 16:22. Their own bootstrap starts the agents anyway.
            cmd -p "$HEX_SDK cube_node_ready && systemctl restart neutron-ovn-metadata-agent"
            cmd -p "$HEX_SDK cube_node_ready && systemctl restart neutron-ovn-vpn-agent"

            # Fail over Ceph dashboard which doesn't work automatically with new active ceph-mgr
            # SDK auto repair cannot help because when inst-ha takes place, not all nodes complete bootstrap
            $CEPH mgr module disable dashboard
            $CEPH mgr module enable dashboard
        elif [ $ERR_CODE -eq 6 ] ; then
            Quiet -n cmd -c -- $HEX_SDK os_neutron_worker_scale
        elif [ $ERR_CODE -eq 3 ] ; then
            # restart only stuck and missing agents; catching-up ones self-heal (no db_sync --
            # the agent re-syncs nb_cfg itself; a resource resync is irrelevant here).
            for host in $OVN_META_STUCK $NEUTRON_META_MISSING ; do
                # unreachable is a power/network fault; remote_systemd_restart would exit the loop
                is_sshable $host || continue
                remote_systemd_restart $host neutron-ovn-metadata-agent
            done
        elif [ $ERR_CODE -eq 7 ] ; then
            # re-fire the status event for just the affected ports -- no service
            # restart, and it notifies nova so an in-flight build still recovers.
            # (a db_sync can't help here: ovn_db_sync never touches port status)
            Quiet -n cmd -c -- $HEX_SDK os_neutron_ovn_port_status_resync $OVN_STALE_PORTS
            sleep 10
            # didn't take: bounce neutron-server one node at a time (its IDL
            # reconnect re-derives every port). No grace period on the re-check --
            # the toggle above refreshed updated_at.
            if [ -n "$(OVN_PORT_STALE_MIN_AGE=0 $HEX_SDK os_neutron_ovn_port_status_stale $OVN_STALE_PORTS)" ] ; then
                for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
                    remote_systemd_restart $node neutron-server
                    sleep 20
                    [ -n "$(OVN_PORT_STALE_MIN_AGE=0 $HEX_SDK os_neutron_ovn_port_status_stale $OVN_STALE_PORTS)" ] || break
                done
            fi
        else
            $HEX_SDK ovn_neutron_db_sync
            # vpn / ovn-controller agents the check found down or missing. The list is on
            # fd 3: ssh in the loop would read the rest of it from stdin.
            local host srv
            while read -r host srv <&3 ; do
                [ -n "$host" ] || continue
                is_sshable $host || continue
                remote_systemd_restart $host $srv
            done 3<<< "$NEUTRON_AGENT_RESTART"
        fi
    fi
}

health_neutron_repair()
{
    # Wait for catching-up metadata agents to converge before escalating: the manual path
    # must return a healthy agent, and the bootstrap/delete below would reset a still-
    # catching-up agent's sync. (auto_repair just leaves it to self-heal.)
    _ovn_metadata_wait_caught_up 120

    # A full neutron bootstrap is expensive (~75s) and set_ready invokes this
    # twice; only re-bootstrap when the OVN/neutron agents aren't already healthy.
    local agents="$($OPENSTACK network agent list -f value -c Binary -c Alive -c Host 2>/dev/null)"
    if [ -z "$agents" ] || echo "$agents" | awk 'tolower($2) == "false" {f=1} END {exit !f}' \
       || [ -n "$(_health_neutron_missing_agents "$agents" "${CUBE_NODE_COMPUTE_HOSTNAMES[@]}")" ] ; then
        cmd $HEX_CFG bootstrap neutron
    fi

    $HEX_SDK ovn_neutron_db_sync

    local net_id=$($OPENSTACK subnet list | awk '/ lb-mgmt-subnet / {print $6}')
    if [ -n "$net_id" ] ; then
        $OPENSTACK port delete $($OPENSTACK port list --network $net_id -f value -c ID -c Name 2>/dev/null | grep diag | awk '{print $1}') >/dev/null 2>&1
    fi

    local agent_list=$($OPENSTACK network agent list -f json -c ID -c Alive)
    for i in $(echo $agent_list | jq -r ".[].ID") ; do
        alive=$(echo $agent_list | jq -r ".[] | select(.ID == \"$i\").Alive")
        if [ "x$alive" = "xfalse" ] ; then
            $OPENSTACK network agent delete $i
        fi
    done

    # Port status stale vs OVN (ERR_CODE 7): bounce neutron-server one node at a
    # time. Nothing above touches port status, and check_repair has already
    # accepted disruption, so skip the toggle the auto path tries first.
    local stale_ports="$($HEX_SDK os_neutron_ovn_port_status_stale)"
    if [ -n "$stale_ports" ] ; then
        for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
            remote_systemd_restart $node neutron-server
            sleep 20
            # named ports, no grace period: a port that plugged since must
            # not keep the loop going
            [ -n "$(OVN_PORT_STALE_MIN_AGE=0 $HEX_SDK os_neutron_ovn_port_status_stale $stale_ports)" ] || break
        done
    fi
}

health_glance_report()
{
    DESCRIPTION+="images: $($OPENSTACK image list -f value -c ID | wc -l )"
    _health_report ${FUNCNAME[0]}
}

health_glance_check()
{
    stale_api_check_repair openstack-glance-api 9292 glance-api python3

    ERR_LOG="journalctl -n $ERR_LOGSIZE -u openstack-glance-api"
    if ! _health_api_reachable glance ; then
        ERR_CODE=1
    else
        for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
            if ! is_remote_running $node openstack-glance-api ; then
                ERR_CODE=2
                ERR_MSG+="glance-api on $node is down\n"
            fi
        done
    fi

    _health_fail_log
}

_health_glance_auto_repair()
{
    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        if ! is_remote_running $node openstack-glance-api ; then
            remote_systemd_restart $node openstack-glance-api
        fi
    done
}

health_glance_repair()
{
    cmd $HEX_CFG restart_glance
}

health_cinder_report()
{
    [ "$VERBOSE" != "1" ] || $OPENSTACK volume service list
    _health_report ${FUNCNAME[0]}
}

health_cinder_check()
{
    stale_api_check_repair openstack-cinder-api 8776 cinder-api python3

    local service_stats="$($OPENSTACK volume service list -f value -c Binary -c Host -c Status -c State 2>/dev/null)"
    local scheduler_up=$(echo "$service_stats" | grep scheduler | grep -i enabled | grep -i up | wc -l )
    local scheduler_down=$(echo "$service_stats" | grep scheduler | grep -i enabled | grep -i down | wc -l )
    local volume_up=$(echo "$service_stats" | grep volume | grep -i enabled | grep -i up | wc -l )
    local volume_down=$(echo "$service_stats" | grep volume | grep -i enabled | grep -i down | wc -l )
    local backup_up=$(echo "$service_stats" | grep backup | grep -i enabled | grep -i up | wc -l )
    local backup_down=$(echo "$service_stats" | grep backup | grep -i enabled | grep -i down | wc -l )

    if ! _health_api_reachable cinder ; then
        ERR_CODE=1
        ERR_LOG="journalctl -n $ERR_LOGSIZE -u openstack-cinder-volume"
    elif [ -z "$service_stats" ] ; then
        ERR_LOG="journalctl -n $ERR_LOGSIZE -u openstack-cinder-api"
        ERR_CODE=2
    elif [ "$scheduler_up" == "0" -o "$scheduler_down" != "0" ] ; then
        ERR_LOG="journalctl -n $ERR_LOGSIZE -u openstack-cinder-scheduler"
        ERR_CODE=3
    elif [ "$volume_up" == "0" -o "$volume_down" != "0" ] ; then
        ERR_LOG="journalctl -n $ERR_LOGSIZE -u openstack-cinder-volume"
        ERR_CODE=4
    elif [ "$backup_up" == "0" -o "$backup_down" != "0" ] ; then
        ERR_LOG="journalctl -n $ERR_LOGSIZE -u openstack-cinder-backup"
        ERR_CODE=5
    fi

    # feed _health_cinder_auto_repair the down services ("Binary Host ... enabled
    # down") so it can restart them; ceph health detail alone has no such lines.
    ERR_MSG+=$'\n'"$(echo "$service_stats" | grep -iE 'enabled.*down')"
    ERR_MSG+="`$CEPH health detail`"
    _health_fail_log
}

_health_cinder_auto_repair()
{
    readarray entry_array <<<"$(echo "$ERR_MSG" | awk '/enabled.*down/{print $1" "$2}' | sort)"
    declare -p entry_array > /dev/null
    for entry in "${entry_array[@]}" ; do
        local srv=$(echo $entry | awk '{print $1}')
        local host=$(echo $entry | awk '{print $2}' | tr -d '\n')
        if [ "$srv" == "cinder-volume" ] ; then
            if [ $(cubectl node list -r control | wc -l) -eq 1 ] ; then
                systemctl restart openstack-$srv
            else
                Quiet -n pcs resource cleanup cinder-volume
                Quiet -n pcs resource enable cinder-volume
                Quiet -n pcs resource restart cinder-volume
            fi
        else
            if [ -n "$host" -a -n "$srv" ] ; then
                remote_systemd_restart $host openstack-$srv
            fi
        fi
    done
}

health_cinder_repair()
{
    cmd $HEX_CFG restart_cinder
}

health_manila_report()
{
    _health_report ${FUNCNAME[0]}
}

health_manila_check()
{
    stale_api_check_repair openstack-manila-api 8786 manila-api python3
    local service_stats="$($OPENSTACK share service list 2>/dev/null)"
    local scheduler_up=$(echo "$service_stats" | grep manila-scheduler | grep -i enabled | grep -i up | wc -l )
    local scheduler_down=$(echo "$service_stats" | grep manila-scheduler | grep -i enabled | grep -i down | wc -l )
    local share_up=$(echo "$service_stats" | grep manila-share | grep -i enabled | grep -i up | wc -l )
    local share_down=$(echo "$service_stats" | grep manila-share | grep -i enabled | grep -i down | wc -l )
    local share_total=$(cubectl node list -r compute -j | jq -r .[].hostname | head -3 | wc -l)
    # Count HOSTS with a share up, not rows: with N backends each node runs one
    # manila-share per backend, so rows vs a node count reports "share down" on
    # every healthy multi-backend cluster.
    local share_hosts_up=$(echo "$service_stats" | grep manila-share | grep -i enabled | grep -i up \
        | awk '{for(i=1;i<=NF;i++) if($i ~ /@/) {split($i,a,"@"); print a[1]; break}}' | sort -u | wc -l)

    if [ -z "$service_stats" ] ; then
        ERR_LOG="journalctl -n $ERR_LOGSIZE -u openstack-manila-api"
        ERR_CODE=2
    elif [ "$scheduler_up" == "0" -o "$scheduler_down" != "0" ] ; then
        ERR_LOG="journalctl -n $ERR_LOGSIZE -u openstack-manila-scheduler"
        ERR_CODE=3
    elif [ "$share_hosts_up" != "$share_total" -o "$share_down" != "0" ] ; then
        ERR_CODE=4
    fi

    ERR_MSG+="$service_stats\n"
    _health_fail_log
}

_health_manila_auto_repair()
{
    if [ $($OPENSTACK network list | grep manila_service_network | wc -l) -gt 1 ] ; then
        $HEX_SDK os_manila_service_network_dedup >/dev/null
    fi
    readarray entry_array <<<"$(echo "$ERR_MSG" | awk '/enabled.*down/{print $4" "$6}' | sort)"
    declare -p entry_array > /dev/null
    for entry in "${entry_array[@]}" ; do
        local srv=$(echo $entry | awk '{print $1}')
        local host=$(echo $entry | awk '{print $2}' | awk -F'@' '{print $1}' | tr -d '\n')
        if [ -n "$host" ] ; then
            if [ -n "$srv" -a "$srv" == "manila-share" ] ; then
                $HEX_SDK os_manila_service_remove $host $srv
            fi
            remote_systemd_restart $host openstack-$srv
        fi
    done
    for node in "${CUBE_NODE_COMPUTE_HOSTNAMES[@]}" ; do
        if [ -n "$node" ] ; then
            remote_systemd_restart $node openstack-manila-share
        fi
    done
}

health_manila_repair()
{
    cmd $HEX_CFG restart_manila
}

health_swift_report()
{
    _health_report ${FUNCNAME[0]}
}

health_swift_check()
{
    local service_stats="$($OPENSTACK object store account show -f json 2>/dev/null)"
    local object_count=$(echo "$service_stats" | jq -r .Objects)

    ERR_LOG="netstat -tunpl | grep 8888"
    $CURL -sf http://$HOSTNAME:8888 >/dev/null
    if [ $? -ne 0 ] ; then
        ERR_CODE=1
    elif [ -z "$service_stats" ] ; then
        ERR_CODE=2
    elif [ ! ${object_count:-0} -ge 0 ] ; then
        ERR_CODE=3
    fi

    local containers=$(echo "$service_stats" | jq -r .Containers)
    local objects=$(echo "$service_stats" | jq -r .Objects)
    DESCRIPTION+="tenant: admin, "
    DESCRIPTION+="containers: ${containers}, "
    DESCRIPTION+="objects: ${objects}"
    ERR_MSG+="$service_stats\n"
    _health_fail_log
}

health_heat_report()
{
    _health_report ${FUNCNAME[0]}
}

health_heat_check()
{
    # No stale_api_check_repair for heat-api or heat-api-cfn any more, as for nova-api: it
    # reads a backed-up accept queue as a hung eventlet server, but under uWSGI a worker
    # takes one request at a time, so a queue on 8004 or 8000 can be requests waiting their
    # turn, and kill -9 would drop them

    # The redirect belongs on the CLI, not on the tail of the pipeline. It was attached to
    # uniq, which has never written to stderr in its life, while the openstack client -- the
    # one command here that does -- was left unguarded. $( ) captures stdout only, so its
    # diagnostics escape the substitution and land in whatever the caller's output is.
    # Measured on accept-3cc against a keystone that closes the connection: two lines of
    # discovery failure per call, reaching the caller on stdout. That is what voided the
    # whole check_service_stats document before check_service started discarding the
    # check's output.
    local service_stats="$($OPENSTACK orchestration service list -f value -c Hostname -c Binary -c Status 2>/dev/null | sort | uniq)"
    local engine_up=$(echo "$service_stats" | grep -i up | wc -l )
    local engine_down=$(echo "$service_stats" | grep -i down | wc -l )

    # heat-api builds that list by asking the engines over RPC, so with every engine
    # stopped it comes back empty and reads as heat-api not answering (code 2), and the
    # repair below finds no "down" line to act on. Ask systemd on each node instead.
    local node engine_stopped=""
    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        is_remote_running $node openstack-heat-engine || engine_stopped+="$node heat-engine down\n"
    done

    if ! _health_api_reachable heat ; then
        ERR_CODE=1
    elif [ -n "$engine_stopped" ] ; then
        ERR_CODE=3
        ERR_LOG="journalctl -n $ERR_LOGSIZE -u openstack-heat-engine"
        ERR_MSG+="$engine_stopped"
    elif [ -z "$service_stats" ] ; then
        ERR_CODE=2
        ERR_LOG="journalctl -n $ERR_LOGSIZE -u openstack-heat-api"
    elif [ "$engine_up" == "0" ] ; then
        ERR_CODE=3
        ERR_LOG="journalctl -n $ERR_LOGSIZE -u openstack-heat-engine"
    fi

    DESCRIPTION+="engine up/down: ${engine_up}/${engine_down}"
    ERR_MSG+="$service_stats\n"
    _health_fail_log
}

_health_heat_auto_repair()
{
    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        if ! is_remote_running $node openstack-heat-api ; then
            remote_systemd_restart $node openstack-heat-api
        elif ! is_remote_running $node openstack-heat-api-cfn ; then
            remote_systemd_restart $node openstack-heat-api-cfn
        fi
    done

    readarray entry_array <<<"$(echo -e "$ERR_MSG" | awk '/down/{print $1" "$2}' | sort -u)"
    declare -p entry_array > /dev/null
    for entry in "${entry_array[@]}" ; do
        local srv=$(echo $entry | awk '{print $2}')
        local host=$(echo $entry | awk '{print $1}')
        if [ -n "$host" ] ; then
            remote_systemd_restart $host openstack-$srv
        fi
    done
}

health_heat_repair()
{
    Quiet -n cmd -c $HEX_CFG restart_heat
}

health_octavia_report()
{
    _health_report ${FUNCNAME[0]}
}

health_octavia_check()
{
    stale_api_check_repair octavia-api 9876 octavia-api python3

    if ! _health_api_reachable octavia ; then
        ERR_CODE=1
    elif cube_cluster_ready && $HEX_SDK os_planned_maintenance_stale ; then
        # Ahead of the health-manager-down code, which is only its symptom.
        ERR_MSG+="planned-maintenance marker stale (>30min) on a ready cluster; octavia health-manager gated off\n"
        ERR_CODE=13
    else
        for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
            if ! is_remote_running $node octavia-api ; then
                ERR_MSG+="octavia-api on $node is not running\n"
                ERR_CODE=3
                ERR_LOG="journalctl -n $ERR_LOGSIZE -u octavia-api"
            elif ! is_remote_running $node octavia-housekeeping ; then
                ERR_MSG+="octavia-housekeeping on $node is not running\n"
                ERR_CODE=4
                ERR_LOG="journalctl -n $ERR_LOGSIZE -u octavia-housekeeping"
            fi
        done
        ERR_LOG="ip addr show"
        for node in "${CUBE_NODE_COMPUTE_HOSTNAMES[@]}" ; do
            if remote_run $node hex_sdk is_first_three_compute_node ; then
                if ! remote_run $node ovs-vsctl port-to-br octavia-hm0 >/dev/null 2>&1 ; then
                    ERR_MSG+="no octavia-hm0 ovn port found on $node\n"
                    ERR_CODE=5
                elif remote_run $node ip link show octavia-hm0 | grep -q DOWN ; then
                    ERR_MSG+="no link octavia-hm0 found on $node\n"
                    ERR_CODE=6
                elif ! remote_run $node route -n | grep -q octavia-hm0 ; then
                    ERR_MSG+="no route from octavia-hm0 found on $node\n"
                    ERR_CODE=7
                elif ! is_remote_running $node octavia-worker ; then
                    ERR_MSG+="octavia-worker on $node is not running\n"
                    ERR_CODE=8
                elif ! is_remote_running $node octavia-health-manager ; then
                    ERR_MSG+="octavia-health-manager on $node is not running\n"
                    ERR_CODE=9
                elif ! remote_run $node hex_sdk os_octavia_cfg_ids_ok ; then
                    ERR_MSG+="empty lb-mgmt ids in octavia.conf on $node\n"
                    ERR_CODE=10
                elif ! remote_run $node hex_sdk os_octavia_hm_port_bound ; then
                    ERR_MSG+="octavia-hm0 port not bound in ovn on $node\n"
                    ERR_CODE=11
                fi
            fi
        done

        if [ $ERR_CODE -eq 0 ] ; then
            local lberr=$($HEX_SDK os_octavia_lb_error_list 2>/dev/null | tr '\n' ' ')
            if [ -n "$(echo $lberr)" ] ; then
                ERR_MSG+="load balancer(s) in ERROR: $lberr\n"
                ERR_CODE=12
            fi
        fi

        if [ $ERR_CODE -eq 0 ] ; then
            local ampmsg=$($HEX_SDK os_octavia_amp_image_release_check 2>/dev/null)
            if [ -n "$ampmsg" ] ; then
                ERR_MSG+="$ampmsg\n"
                ERR_CODE=14
            fi
        fi
    fi

    _health_fail_log
}

_health_octavia_auto_repair()
{
    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        if ! is_remote_running $node octavia-api ; then
            remote_systemd_restart $node octavia-api
        elif ! is_remote_running $node octavia-housekeeping ; then
            remote_systemd_restart $node octavia-housekeeping
        fi
    done

    for node in "${CUBE_NODE_COMPUTE_HOSTNAMES[@]}" ; do
        if remote_run $node hex_sdk is_first_three_compute_node ; then
            # octavia-hm0 missing/down/unrouted (codes 5/6/7): lightweight bring-up
            # on that node -- fast + idempotent (no port recreate, no reconfig, no
            # service churn), so it's overlap-safe on the periodic auto_repair. The
            # heavy reinit_octavia stays in health_octavia_repair (deliberate path).
            if ! remote_run $node ovs-vsctl port-to-br octavia-hm0 >/dev/null 2>&1 \
               || remote_run $node ip link show octavia-hm0 2>/dev/null | grep -q DOWN \
               || ! remote_run $node route -n 2>/dev/null | grep -q octavia-hm0 ; then
                Quiet -n remote_run $node hex_sdk os_octavia_hm0_up
            elif ! is_remote_running $node octavia-worker ; then
                remote_systemd_restart $node octavia-worker
            elif ! is_remote_running $node octavia-health-manager ; then
                remote_systemd_restart $node octavia-health-manager
            elif ! remote_run $node hex_sdk os_octavia_cfg_ids_ok ; then
                # re-stamp only (code 10); no port recreate, so it stays far
                # cheaper than the reinit_octavia in health_octavia_repair
                Quiet -n remote_run $node $HEX_CFG reconfig_octavia
            fi
        fi
    done
}

health_octavia_repair()
{
    # Deliberate full repair: reinit_octavia on EVERY relevant node, not just
    # master + the invoking node. Master runs first (it owns the shared lb-mgmt
    # resources, and non-master node_init ssh's to it for the CIDR); then every
    # other first-three-compute node runs in parallel. reinit_octavia is heavy
    # (~2min/node incl. ReconfigMain), but this is the serialized, operator/roll
    # -triggered path -- it can't overlap a periodic round, so the cost is fine.
    local master=$CUBE_NODE_CONTROL_HOSTNAMES node pids=""

    # code 12 first: issuing the failover is async and takes seconds. Behind the
    # reinit loop it never runs -- that loop outlasts the repair round.
    Quiet -n $HEX_SDK os_octavia_lb_failover_errored

    Quiet -n remote_run $master $HEX_CFG reinit_octavia
    for node in "${CUBE_NODE_COMPUTE_HOSTNAMES[@]}" ; do
        [ "$node" = "$master" ] && continue
        if remote_run $node hex_sdk is_first_three_compute_node ; then
            Quiet -n remote_run $node $HEX_CFG reinit_octavia &
            pids="$pids $!"
        fi
    done
    for p in $pids ; do wait "$p" ; done

    # again for any LB whose failover needed the datapath the reinit restored;
    # recovered ones are no longer in the ERROR list, so usually a no-op.
    Quiet -n $HEX_SDK os_octavia_lb_failover_errored
}

health_designate_report()
{
    [ "$VERBOSE" != "1" ] || $OPENSTACK dns service list
    _health_report ${FUNCNAME[0]}
}

# Does <node>'s named take rndc from here with designate's key? designate-worker drives each
# control's named that way, at its management address (pools.yaml). named's control channel
# is IPv4 only, so the probe uses that address and not the hostname, which can resolve to ::1
# first. On failure, prints rndc's first line. #2271: a named out of sockets stays running but
# refuses rndc, and answers SERVFAIL to everything it has to forward.
_health_named_rndc()
{
    local addr=$(echo "$CUBE_NODE_CONTROL_JSON" | jq -r ".[] | select(.hostname == \"$1\") | .ip.management")
    local out rc
    out=$(timeout $SRVSTO rndc -k /etc/designate/rndc.key -s ${addr:-$1} status 2>&1)
    rc=$?
    [ $rc -eq 0 ] && return 0
    [ $rc -eq 124 ] && out="no answer in ${SRVSTO}s"
    echo "${out%%$'\n'*}"
    return 1
}

# Run on a control: the forwarders in /etc/named.conf and the nameservers in net.dns, each sorted,
# as "<forwarders>|<net.dns>". config_designate renders the first from the second, so they differ
# only when named.conf was edited or not rendered again. Nothing is looked up: what a name resolves
# to depends on zones and upstreams the user controls. #2394.
health_named_forwarders()
{
    local fwd dns
    fwd=$(sed -e 's|//.*||' -e 's|#.*||' /etc/named.conf | tr '\n' ' ' \
          | grep -oE 'forwarders[[:space:]]*\{[^}]*\}' | head -n 1 \
          | sed -e 's/.*{//' -e 's/}//' | tr ';' '\n' | awk 'NF{print $1}' | sort | paste -sd' ' -)
    dns=$(source /usr/sbin/hex_tuning /etc/settings.txt net.dns 2>/dev/null
          printf '%s\n' "${T_net_dns_primary:-}" "${T_net_dns_secondary:-}" "${T_net_dns_tertiary:-}" \
          | awk 'NF' | sort | paste -sd' ' -)
    echo "$fwd|$dns"
}

# Fails, printing both lists, when named on <node> forwards to other servers than net.dns names.
# A node where this cannot run (ssh, a hex_sdk without it) is not a fault.
_health_named_forward()
{
    local res fwd dns
    res=$(timeout $((SRVSTO + 10)) ssh -n root@$1 $HEX_SDK health_named_forwarders 2>/dev/null) || return 0
    [[ "$res" == *"|"* ]] || return 0
    fwd=${res%%|*} dns=${res#*|}
    [ "$fwd" = "$dns" ] && return 0
    echo "named forwards to ${fwd:-none}, net.dns is ${dns:-none}"
    return 1
}

health_designate_check()
{
    # No stale_api_check_repair for designate-api any more, as for nova-api: it reads a
    # backed-up accept queue as a hung eventlet server, but under uWSGI a worker takes one
    # request at a time, so a queue on 9001 can be requests waiting their turn, and kill -9
    # would drop them

    local res
    local service_stats="$($OPENSTACK dns service list -f value -c hostname -c service_name -c status 2>/dev/null)"
    local api_up=$(echo "$service_stats" | grep api | grep -i up | wc -l )
    local api_down=$(echo "$service_stats" | grep api | grep -i down | wc -l )
    local central_up=$(echo "$service_stats" | grep central | grep -i up | wc -l )
    local central_down=$(echo "$service_stats" | grep central | grep -i down | wc -l )
    local worker_up=$(echo "$service_stats" | grep worker | grep -i up | wc -l )
    local worker_down=$(echo "$service_stats" | grep worker | grep -i down | wc -l )
    local producer_up=$(echo "$service_stats" | grep producer | grep -i up | wc -l )
    local producer_down=$(echo "$service_stats" | grep producer | grep -i down | wc -l )
    local mdns_up=$(echo "$service_stats" | grep mdns | grep -i up | wc -l )
    local mdns_down=$(echo "$service_stats" | grep mdns | grep -i down | wc -l )

    if ! _health_api_reachable designate ; then
        ERR_CODE=1
    elif [ -z "$service_stats" ] ; then
        ERR_CODE=2
    elif [ "$api_up" == "0" -o "$api_down" != "0" ] ; then
        ERR_CODE=9
    elif [ "$central_up" == "0" -o "$central_down" != "0" ] ; then
        ERR_CODE=10
    elif [ "$worker_up" == "0" -o "$worker_down" != "0" ] ; then
        ERR_CODE=11
    elif [ "$producer_up" == "0" -o "$producer_down" != "0" ] ; then
        ERR_CODE=12
    elif [ "$mdns_up" == "0" -o "$mdns_down" != "0" ] ; then
        ERR_CODE=13
    else
        for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
            if ! is_remote_running $node designate-api ; then
                ERR_CODE=3
                ERR_LOG="journalctl -n $ERR_LOGSIZE -u designate-api"
            elif ! is_remote_running $node designate-central ; then
                ERR_CODE=4
                ERR_LOG="journalctl -n $ERR_LOGSIZE -u designate-central"
            elif ! is_remote_running $node designate-worker ; then
                ERR_CODE=5
                ERR_LOG="journalctl -n $ERR_LOGSIZE -u designate-worker"
            elif ! is_remote_running $node designate-producer ; then
                ERR_CODE=6
                ERR_LOG="journalctl -n $ERR_LOGSIZE -u designate-producer"
            elif ! is_remote_running $node designate-mdns ; then
                ERR_CODE=7
                ERR_LOG="journalctl -n $ERR_LOGSIZE -u designate-mdns"
            elif ! is_remote_running $node named ; then
                ERR_CODE=8
                ERR_LOG="journalctl -n $ERR_LOGSIZE -u named"
            elif ! res=$(_health_named_rndc $node) ; then
                ERR_CODE=14
                ERR_LOG="journalctl -n $ERR_LOGSIZE -u named"
                ERR_MSG+="$node named refuses rndc: $res\n"
            elif ! res=$(_health_named_forward $node) ; then
                ERR_CODE=15
                ERR_LOG="journalctl -n $ERR_LOGSIZE -u named"
                ERR_MSG+="$node named forwarders differ from net.dns: $res\n"
            fi
        done
    fi

    ERR_MSG+="$service_stats\n"
    _health_fail_log
}

_health_designate_auto_repair()
{
    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        if ! is_remote_running $node designate-api ; then
            remote_systemd_restart $node designate-api
        elif ! is_remote_running $node designate-central ; then
            remote_systemd_restart $node designate-central
        elif ! is_remote_running $node designate-worker ; then
            remote_systemd_restart $node designate-worker
        elif ! is_remote_running $node designate-producer ; then
            remote_systemd_restart $node designate-producer
        elif ! is_remote_running $node designate-mdns ; then
            remote_systemd_restart $node designate-mdns
        elif ! is_remote_running $node named || ! _health_named_rndc $node >/dev/null ; then
            local master=$(cubectl node list -r control -j | jq -r .[].hostname | head -n 1)
            remote_run $master timeout $SRVSTO /usr/local/bin/cubectl node rsync -r control /etc/designate/rndc.key
            remote_systemd_restart $node named
        fi
    done

    readarray entry_array <<<"$(echo "$ERR_MSG" | awk '/DOWN/{print $1" "$2}' | sort)"
    declare -p entry_array > /dev/null
    for entry in "${entry_array[@]}" ; do
        local srv=$(echo $entry | awk '{print $2}')
        local host=$(echo $entry | awk '{print $1}')
        if [ -n "$host" ] ; then
            remote_systemd_restart $host designate-$srv
        fi
    done
}

health_designate_repair()
{
    local master=$CUBE_NODE_CONTROL_HOSTNAMES
    Quiet -n remote_run $master timeout $SRVSTO /usr/local/bin/cubectl node rsync -r control /etc/designate/rndc.key
    Quiet -n cmd -c $HEX_CFG restart_designate
}

health_masakari_report()
{
    _health_report ${FUNCNAME[0]}
}

health_masakari_check()
{
    source hex_tuning $SETTINGS_TXT cubesys.ha
    stale_api_check_repair masakari-api 15868 masakari-api python3

    $CURL -sf http://$HOSTNAME:15868 >/dev/null
    if [ $? -ne 0 ] ; then
        ERR_CODE=1
    elif cube_cluster_ready && $HEX_SDK os_planned_maintenance_stale ; then
        # Reported ahead of the monitor-down codes below: those are its symptom.
        ERR_MSG+="planned-maintenance marker stale (>30min) on a ready cluster; instance-HA monitors gated off\n"
        ERR_CODE=9
    else
        for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
            if ! is_remote_running $node masakari-api ; then
                ERR_MSG+="masakari-api on $node is not running\n"
                ERR_CODE=3
                ERR_LOG="journalctl -n $ERR_LOGSIZE -u masakari-api"
            elif ! is_remote_running $node masakari-engine ; then
                ERR_MSG+="masakari-engine on $node is not running\n"
                ERR_CODE=4
                ERR_LOG="journalctl -n $ERR_LOGSIZE -u masakari-engine"
            fi
        done
        for node in "${CUBE_NODE_COMPUTE_HOSTNAMES[@]}" ; do
            if [ "$T_cubesys_ha" = "true" ] && ! is_remote_running $node masakari-processmonitor ; then
                ERR_MSG+="masakari-processmonitor on $node is not running\n"
                ERR_CODE=5
                ERR_LOG="journalctl -n $ERR_LOGSIZE -u masakari-processmonitor"
            elif [ "$T_cubesys_ha" = "true" ] && ! is_remote_running $node masakari-hostmonitor ; then
                ERR_MSG+="masakari-hostmonitor on $node is not running\n"
                ERR_CODE=6
                ERR_LOG="journalctl -n $ERR_LOGSIZE -u masakari-hostmonitor"
            elif ! is_remote_running $node masakari-instancemonitor ; then
                ERR_MSG+="masakari-instancemonitor on $node is not running\n"
                ERR_CODE=7
                ERR_LOG="journalctl -n $ERR_LOGSIZE -u masakari-instancemonitor"
            fi
        done

        # instance-HA is OFF for these. Report only -- an operator may have set
        # the flag deliberately, so never auto-clear it.
        if [ $ERR_CODE -eq 0 ] ; then
            local maint=$($HEX_SDK os_masakari_maintenance_hosts 2>/dev/null | tr '\n' ' ')
            if [ -n "$(echo $maint)" ] ; then
                ERR_MSG+="instance-HA is off for: $maint (masakari on_maintenance)\n"
                ERR_CODE=8
            fi
        fi
    fi

    _health_fail_log
}

_health_masakari_auto_repair()
{
    source hex_tuning $SETTINGS_TXT cubesys.ha
    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        if ! is_remote_running $node masakari-api ; then
            remote_systemd_restart $node masakari-api
        elif ! is_remote_running $node masakari-engine ; then
            remote_systemd_restart $node masakari-engine
        fi
    done
    for node in "${CUBE_NODE_COMPUTE_HOSTNAMES[@]}" ; do
        if [ "$T_cubesys_ha" = "true" ] && ! is_remote_running $node masakari-processmonitor ; then
            remote_systemd_restart $node masakari-processmonitor
        elif [ "$T_cubesys_ha" = "true" ] && ! is_remote_running $node masakari-hostmonitor ; then
            remote_systemd_restart $node masakari-hostmonitor
        elif ! is_remote_running $node masakari-instancemonitor ; then
            remote_systemd_restart $node masakari-instancemonitor
        fi
    done
}

health_masakari_repair()
{
    cmd $HEX_CFG restart_masakari
}

health_watcher_report()
{
    [ "$VERBOSE" != "1" ] || $OPENSTACK optimize service list
    _health_report ${FUNCNAME[0]}
}

health_watcher_check()
{
    stale_api_check_repair openstack-watcher-api 9322 watcher-api python3

    local service_stats="$($OPENSTACK optimize service list -f value -c Name -c Host -c Status 2>/dev/null)"
    local applier_up=$(echo "$service_stats" | grep watcher-applier | grep -i ACTIVE | wc -l )
    local applier_down=$(echo "$service_stats" | grep watcher-applier | grep -i FAILED | wc -l )
    local engine_up=$(echo "$service_stats" | grep watcher-decision-engine | grep -i ACTIVE | wc -l )
    local engine_down=$(echo "$service_stats" | grep watcher-decision-engine | grep -i FAILED | wc -l )

    if [ -z "$service_stats" ] ; then
        ERR_CODE=2
    elif [ "$applier_up" == "0" -o "$applier_down" != "0" ] ; then
        ERR_CODE=3
        ERR_LOG="journalctl -n $ERR_LOGSIZE -u openstack-watcher-applier"
    elif [ "$engine_up" == "0" -o "$engine_down" != "0" ] ; then
        ERR_CODE=4
        ERR_LOG="journalctl -n $ERR_LOGSIZE -u openstack-watcher-decision-engine"
    fi

    ERR_MSG+="$service_stats\n"
    _health_fail_log
}

_health_watcher_auto_repair()
{
    readarray entry_array <<<"$(echo "$ERR_MSG" | awk '/FAILED/{print $1" "$2}' | sort)"
    declare -p entry_array > /dev/null
    for entry in "${entry_array[@]}" ; do
        local srv=$(echo $entry | awk '{print $1}')
        local host=$(echo $entry | awk '{print $2}')
        if [ -n "$host" ] ; then
            remote_systemd_restart $host openstack-$srv
        fi
    done
}

health_watcher_repair()
{
    cmd -c $HEX_CFG restart_watcher
}

health_k3s_report()
{
    _health_report ${FUNCNAME[0]}
}

health_k3s_check()
{
    iptables-save >/tmp/iptables
    if ! cubectl config check k3s 2>/dev/null ; then
        ERR_CODE=1
        ERR_LOG="journalctl -n $ERR_LOGSIZE -u k3s"
        ERR_MSG+="`cubectl config status k3s`\n"
    elif [ $(diff <(sed 's/^# .*//' /run/iptables 2>/dev/null) <(sed 's/^# .*//' /tmp/iptables 2>/dev/null) | wc -l) -gt 1000 ] ; then
        ERR_CODE=2
        ERR_MSG+="`cat /tmp/iptables`\n"
    fi

    _health_fail_log
}

_health_k3s_auto_repair()
{
    if [ "$ERR_CODE" == "2" ] ; then
        $HEX_SDK network_ipt_restore
    fi
}

health_k3s_repair()
{
    Quiet -n cubectl config repair k3s
}

health_rancher_report()
{
    _health_report ${FUNCNAME[0]}
}

health_rancher_check()
{
    T_rancher_enabled=$(grep rancher.enabled $SETTINGS_TXT | tail -1 | awk -F'= ' '{print $2}' | tr -d '\n')
    if [ "$T_rancher_enabled" == "false" ] ; then
        return 0
    fi

    if ! cubectl config check rancher 2>/dev/null ; then
        ERR_CODE=1
    fi

    ERR_MSG+="`cubectl config status rancher`\n"
    _health_fail_log
}

health_rancher_repair()
{
    Quiet -n cubectl config repair rancher
}

# purge existing rancher data (USE WITH CAUTIONS)
health_rancher_rebuild()
{
    cmd cubectl config reset --hard rancher k3s
    cmd cubectl config commit k3s rancher
}

health_opensearch_report()
{
    _health_report ${FUNCNAME[0]}
}

health_opensearch_check()
{
    ERR_LOG="journalctl -n $ERR_LOGSIZE -u opensearch"
    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        if ! is_remote_running $node opensearch ; then
            err_code=1
            ERR_MSG+="opensearch on $node is not running\n"
        fi
    done
    local node_total=${#CUBE_NODE_CONTROL_HOSTNAMES[@]}
    local stats=$($CURL -q http://localhost:9200/_cluster/health 2>/dev/null)
    local status=$(echo $stats | jq -r .status)
    local online=$(echo $stats | jq -r .number_of_nodes)

    if [ "$node_total" != "$online" ] ; then
        ERR_CODE=2
    elif [ "$status" != "green" ] ; then
        ERR_CODE=3
    fi

    ERR_MSG+="$stats\n"
    _health_fail_log
}

health_opensearch_repair()
{
    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        remote_systemd_restart $node opensearch
    done
}


health_zookeeper_report()
{
    _health_report ${FUNCNAME[0]}
}

# Count $1's registered brokers, retrying a lost or short reply; empty if never answered
_health_zookeeper_brokers()
{
    local node=$1 want=$2 out n="" try
    for try in 1 2 3 ; do
        out=$(printf dump | nc -w 5 $node 2181 2>/dev/null)
        if [ -n "$out" ] ; then
            n=$(grep -c brokers <<< "$out")
            [ "$n" = "$want" ] && break
        fi
        [ $try -lt 3 ] && sleep 2
    done
    echo $n
}

health_zookeeper_check()
{
    local node_total=$(cubectl node list -r control | wc -l)

    ERR_LOG="journalctl -n $ERR_LOGSIZE -u zookeeper"
    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        if ! is_remote_running $node zookeeper ; then
            ERR_CODE=1
            ERR_MSG+="zookeeper on $node is not running\n"
        fi
        local online=$(_health_zookeeper_brokers $node $node_total)
        if [ -z "$online" ] ; then
            ERR_CODE=2
            ERR_MSG+="zookeeper on $node did not answer the broker probe\n"
        elif [ "$node_total" != "$online" ] ; then
            ERR_CODE=2
            ERR_MSG+="$online/$node_total brokers are online\n"
        fi
    done

    _health_fail_log
}

# zookeeper and kafka run on every control node, and every broker is registered in
# zookeeper: the "brokers online" signal health_zookeeper_check uses. A peer that is not
# sshable (bounded, cached) fails it at once rather than costing a TCP connect timeout.
_health_datapipe_up()
{
    local node total=${#CUBE_NODE_CONTROL_HOSTNAMES[@]}
    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        is_local_node $node || is_sshable $node || return 1
        is_remote_running $node zookeeper && is_remote_running $node kafka || return 1
        [ "$(_health_zookeeper_brokers $node $total)" = "$total" ] || return 1
    done
}

# Start zookeeper and kafka on the control nodes where they are stopped. A stopped
# broker on intact data only needs starting; the deep repair, which wipes the datapipe
# on every node, must not be the first thing it gets. Both units are Type=simple, so
# "running" right after a start says nothing about a broker that dies seconds later:
# wait, bounded (90 s of wall clock), for every broker to register before calling it up.
# Returns 0 started and up, 1 nothing was stopped, 2 started but not up in time.
_health_datapipe_start_stopped()
{
    local node started=0
    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        if ! is_remote_running $node zookeeper ; then
            remote_systemd_start $node zookeeper
            started=1
        fi
        if ! is_remote_running $node kafka ; then
            remote_systemd_start $node kafka
            started=1
        fi
    done
    [ $started -eq 1 ] || return 1

    # a peer that cannot be reached will not register: don't wait for it
    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        is_local_node $node || is_sshable $node || return 2
    done
    # wall-clock bound, so the round stays well inside telegraf's 10-minute timeout
    local deadline=$((SECONDS + 90))
    while [ $SECONDS -lt $deadline ] ; do
        sleep 10
        _health_datapipe_up && return 0
    done
    return 2
}

# The manual repairs' front half: start what is stopped and decide whether the deep
# repair may run. Returns 1 (deep repair allowed) only when this call started nothing,
# the datapipe is still not healthy ("$@", if given, is an extra health test run once
# the brokers are up), and no start failed to hold within the last 900 s. A check_repair
# runs the zookeeper repair and then the kafka repair, so a start made by the first
# must not be wiped by the second. A start that never holds (a broker that dies after
# starting) is retried for 900 s after it first failed; after that it is not started
# again and the deep repair (itself behind its own cooldown) gets it.
_health_datapipe_try_start()
{
    local mark=${_DP_START_MARK:-/run/cube_datapipe_start_failed}
    local now=$(date +%s) since recent=0 rc=1
    if [ -f $mark ] ; then
        since=$(cat $mark 2>/dev/null) ; [ -n "$since" ] || since=$now
        [ $((now - since)) -lt 900 ] && recent=1
    fi

    # past the 900 s, starting it again is what has already not worked
    if [ ! -f $mark ] || [ $recent -eq 1 ] ; then
        _health_datapipe_start_stopped
        rc=$?
    fi
    if [ $rc -eq 0 ] ; then
        rm -f $mark
        return 0
    elif [ $rc -eq 2 ] ; then
        [ -f $mark ] || echo $now > $mark
        return 0
    fi

    if _health_datapipe_up && "${@:-true}" ; then
        rm -f $mark
        return 0
    fi
    [ $recent -eq 1 ] && return 0
    rm -f $mark
    return 1
}

# zookeeper dataDir has log.* but no snapshot.*: it cannot start again
_health_zookeeper_snapshot_lost()
{
    local node dir=/tmp/zookeeper/version-2
    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        is_sshable $node || continue
        is_remote_running $node zookeeper && continue
        remote_run $node "ls $dir/log.* >/dev/null 2>&1 && ! ls $dir/snapshot.* >/dev/null 2>&1" && return 0
    done
    return 1
}

health_zookeeper_repair()
{
    if _health_zookeeper_snapshot_lost ; then
        Quiet -n _health_datapipe_deep_repair now
        return 0
    fi
    # "brokers online" (code 2) is what a stopped kafka looks like from zookeeper
    _health_datapipe_try_start && return 0
    # direct call: via $HEX_SDK the running-repair guard skips it
    Quiet -n _health_datapipe_deep_repair
}

health_kafka_report()
{
    _health_report ${FUNCNAME[0]}
}

health_kafka_check()
{
    ERR_LOG="journalctl -n $ERR_LOGSIZE -u kafka"
    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        if ! is_remote_running $node kafka ; then
            ERR_CODE=1
            ERR_MSG+="kafka on $node is not running\n"
        fi
    done

    # A dead broker answers nothing: the checks below would overwrite code 1 (kafka_stats
    # finds no queues -> 6), and the code-6 repair then hangs against the dead broker.
    if [ "$ERR_CODE" == "1" ] ; then
        _OVERRIDE_MAX_ERR=18 _health_fail_log
        return $?
    fi

    # brokers up and registered retire any earlier failed start, whatever the queue
    # checks below find (see _health_datapipe_try_start)
    _health_datapipe_up && rm -f ${_DP_START_MARK:-/run/cube_datapipe_start_failed}

    # check the last line of telegraf log, in this boot: the journal keeps earlier boots,
    # and their last line is no failure of telegraf now (#2198)
    if journalctl -b -u telegraf -n 1 | grep -q "E\!.*Failed.*telegraf.*metrics" ; then
        ERR_CODE=2
        ERR_MSG+="kafka fails to get sys/host metrics\n"
    fi

    # check the last 3 seconds from logstash log
    if awk -v dt="$(date '+%Y-%m-%dT%H:%M:%S' -d '3 second ago')" -F'[[,]' '$2 > dt' /var/log/logstash/logstash.log | grep -q "NOT_LEADER_OR_FOLLOWER" ; then
        ERR_CODE=4
        ERR_MSG+="kafka queues has no leader\n"
    fi

    if awk -v dt="$(date '+%Y-%m-%dT%H:%M:%S' -d '3 second ago')" -F'[[,]' '$2 > dt' /var/log/logstash/logstash.log | grep -q "NOT_COORDINATOR" ; then
        ERR_CODE=5
        ERR_MSG+="kafka queues has no coordinator\n"
    fi

    local queue_num=$($HEX_SDK kafka_stats | grep "PartitionCount: 6" | wc -l)
    # the six that carry the pipeline: telegraf-metrics, telegraf-hc-metrics,
    # telegraf-events-metrics, logs, transformed-logs, events. It used to name metrics and
    # alarms instead of two of those -- both were monasca's and went with it.
    if [ $queue_num -lt 6 ] ; then
        ERR_CODE=6
        ERR_MSG+="kafka has no built-in queues\n"
    fi

    _OVERRIDE_MAX_ERR=18 _health_fail_log
}

_health_kafka_auto_repair()
{
    if [ "$ERR_CODE" == "1" ] ; then
        _health_datapipe_start_stopped
    elif [ "$ERR_CODE" == "2" ] ; then
        if journalctl -b -u telegraf -n 1 | grep -q "E\!.*Failed.*telegraf-metrics" ; then
            $HEX_CFG recreate_kafka_topic "telegraf-metrics"
        fi
        if journalctl -b -u telegraf -n 1 | grep -q "E\!.*Failed.*telegraf-hc-metrics" ; then
            $HEX_CFG recreate_kafka_topic "telegraf-hc-metrics"
        fi
        if journalctl -b -u telegraf -n 1 | grep -q "E\!.*Failed.*telegraf-events-metrics" ; then
            $HEX_CFG recreate_kafka_topic "telegraf-events-metrics"
        fi
    elif [ "$ERR_CODE" == "4" ] ; then
        $HEX_CFG recreate_kafka_topic "transformed-logs"
    elif [ "$ERR_CODE" == "5" ] ; then
        $HEX_CFG recreate_kafka_topic "__consumer_offsets"
    elif [ "$ERR_CODE" == "6" ] ; then
        $HEX_CFG update_kafka_topics
    fi
}

_health_kafka_queues_ok()
{
    [ $($HEX_SDK kafka_stats | grep "PartitionCount: 6" | wc -l) -ge 6 ]
}

health_kafka_repair()
{
    _health_datapipe_try_start _health_kafka_queues_ok || Quiet -n _health_datapipe_deep_repair
    # reset error count to bring back auto_repair()
    rm -f /tmp/health_kafka_error.count
}

health_telegraf_report()
{
    _health_report ${FUNCNAME[0]}
}

health_telegraf_check()
{
    ERR_LOG="journalctl -n $ERR_LOGSIZE -u telegraf"
    for node in "${CUBE_NODE_LIST_HOSTNAMES[@]}" ; do
        if ! ssh root@$node ps ax 2>/dev/null | grep -v grep | grep -q /usr/bin/telegraf ; then
            ERR_CODE=1
            ERR_MSG+="telegraf on $node is not running\n"
        fi
    done

    _health_fail_log
}

health_telegraf_repair()
{
    for node in "${CUBE_NODE_LIST_HOSTNAMES[@]}" ; do
        if ! ssh root@$node ps ax 2>/dev/null | grep -v grep | grep -q /usr/bin/telegraf ; then
            remote_systemd_restart $node telegraf
        fi
    done
}

health_lachesis_report()
{
    _health_report ${FUNCNAME[0]}
}

# the agent serves metrics on its node's management address only (lachesis.yaml http.listen)
_health_lachesis_metrics()
{
    local ip=$(echo "$CUBE_NODE_COMPUTE_JSON" | jq -r --arg h "$1" '.[] | select(.hostname == $h) | .ip.management')
    $CURL -sf -m 5 -o /dev/null http://$ip:9090/metrics
}

health_lachesis_check()
{
    # the agent logs to a file (systemd append:), not the journal
    ERR_LOG="/var/log/lachesis/lachesis.log"

    # CUBE_NODE_COMPUTE_HOSTNAMES is role-bitmask filtered (-r compute), i.e.
    # compute + control-converged + edge-core: exactly the nodes with an agent
    for node in "${CUBE_NODE_COMPUTE_HOSTNAMES[@]}" ; do
        if ! is_remote_running $node lachesis ; then
            ERR_CODE=1
            ERR_MSG+="lachesis on $node is not running\n"
        elif ! _health_lachesis_metrics $node >/dev/null 2>&1 ; then
            ERR_CODE=2
            ERR_MSG+="lachesis on $node is not serving metrics\n"
        fi
    done

    _health_fail_log
}

health_lachesis_repair()
{
    for node in "${CUBE_NODE_COMPUTE_HOSTNAMES[@]}" ; do
        if ! is_remote_running $node lachesis || \
           ! _health_lachesis_metrics $node >/dev/null 2>&1 ; then
            remote_systemd_restart $node lachesis
        fi
    done
}

_health_lachesis_auto_repair()
{
    health_lachesis_repair
}

health_influxdb_report()
{
    _health_report ${FUNCNAME[0]}
}

health_influxdb_check()
{
    local vip=$($HEX_SDK -f json health_vip_report | jq -r .description | cut -d "@" -f2)
    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        if remote_run $node $HEX_SDK is_moderator_node >/dev/null 2>&1 ; then
            [ "x$vip" != "x$node" ] || ERR_CODE=3
            continue
        fi
        if ! is_remote_running $node influxdb ; then
            ERR_CODE=1
            ERR_MSG+="influxdb on $node is not running\n"
            ERR_LOG="journalctl -n $ERR_LOGSIZE -u influxdb"
        fi
        $CURL -sf http://$node:8086 >/dev/null
        if [ $? -eq 7 ] ; then
            ERR_CODE=2
            ERR_MSG+="influxdb on $node doesn't respond\n"
            ERR_LOG="netstat -tunpl | grep 8086"
        fi
    done

    _health_fail_log
}

health_influxdb_repair()
{
    local vip=$($HEX_SDK -f json health_vip_report | jq -r .description | cut -d "@" -f2)
    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        if remote_run $node $HEX_SDK is_moderator_node >/dev/null 2>&1 ; then
            [ "x$vip" != "x$node" ] || pacemaker resource move vip
            continue
        fi
        if ! is_remote_running $node influxdb ; then
            remote_systemd_restart $node influxdb
        fi
        $CURL -sf http://$node:8086 >/dev/null
        if [ $? -eq 7 ] ; then
            remote_systemd_restart $node influxdb
        fi
    done
}

health_alertmanager_report()
{
    _health_report ${FUNCNAME[0]}
}

# Alertmanager runs on every control, moderators included (config_alertmanager.cpp), and
# answers /-/ready once its config is loaded and, clustered, once the gossip has settled.
health_alertmanager_check()
{
    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        if ! is_remote_running $node prometheus-alertmanager ; then
            ERR_CODE=1
            ERR_MSG+="alertmanager on $node is not running\n"
            ERR_LOG="journalctl -n $ERR_LOGSIZE -u prometheus-alertmanager"
            continue
        fi
        if ! $CURL -sf -m 5 -o /dev/null http://$node:9093/-/ready ; then
            ERR_CODE=2
            ERR_MSG+="alertmanager on $node is not ready\n"
            ERR_LOG="journalctl -n $ERR_LOGSIZE -u prometheus-alertmanager"
        fi
    done

    _health_fail_log
}

health_alertmanager_repair()
{
    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        if ! is_remote_running $node prometheus-alertmanager || ! $CURL -sf -m 5 -o /dev/null http://$node:9093/-/ready ; then
            remote_systemd_restart $node prometheus-alertmanager
        fi
    done
}

health_grafana_report()
{
    _health_report ${FUNCNAME[0]}
}

health_grafana_check()
{
    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        if ! is_remote_running $node grafana-server ; then
            ERR_CODE=1
            ERR_MSG+="grafana on $node is not running\n"
            ERR_LOG="journalctl -n $ERR_LOGSIZE -u grafana-server"
        fi
        # grafana listens on loopback only, behind haproxy, so probe it from the node itself
        is_sshable $node && remote_run $node "curl -sf -m 5 -o /dev/null http://127.0.0.1:3000/api/health" >/dev/null 2>&1
        if [ $? -eq 7 ] ; then
            ERR_CODE=2
            ERR_MSG+="grafana on $node doesn't respond\n"
            ERR_LOG="netstat -tunpl | grep 3000"
        fi
    done

    _health_fail_log
}

health_grafana_repair()
{
    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        if ! is_remote_running $node grafana-server ; then
            remote_systemd_restart $node grafana-server
        fi
        # grafana listens on loopback only, behind haproxy, so probe it from the node itself
        is_sshable $node && remote_run $node "curl -sf -m 5 -o /dev/null http://127.0.0.1:3000/api/health" >/dev/null 2>&1
        if [ $? -eq 7 ] ; then
            remote_systemd_restart $node grafana-server
        fi
    done
}


health_prometheus_report()
{
    _health_report ${FUNCNAME[0]}
}

# Prometheus serves every endpoint under the /prometheus route prefix: config_prometheus
# sets --web.external-url=http://localhost/prometheus/ and prometheus derives
# --web.route-prefix from that, so /-/healthy at the root is a 404 on a perfectly healthy
# server. Measured on accept-3cc: :9091/-/healthy 404, :9091/prometheus/-/healthy 200.
health_prometheus_check()
{
    local up
    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        if ! is_remote_running $node prometheus ; then
            ERR_CODE=1
            ERR_MSG+="prometheus on $node is not running\n"
            ERR_LOG="journalctl -n $ERR_LOGSIZE -u prometheus"
            continue
        fi
        if ! $CURL -sf http://$node:9091/prometheus/-/healthy >/dev/null 2>&1 ; then
            ERR_CODE=2
            ERR_MSG+="prometheus on $node doesn't respond\n"
            ERR_LOG="netstat -tunpl | grep 9091"
            continue
        fi
        # a server that is up but scraping nothing is not monitoring anything, and it
        # reports healthy the whole time -- the liveness probe alone would miss it
        up=$($CURL -sf --data-urlencode 'query=count(up == 1)' \
             http://$node:9091/prometheus/api/v1/query 2>/dev/null \
             | jq -r '.data.result[0].value[1] // 0' 2>/dev/null)
        if [ "${up:-0}" -lt 1 ] 2>/dev/null ; then
            ERR_CODE=3
            ERR_MSG+="prometheus on $node has no scrape target up\n"
            ERR_LOG="$CURL -s http://$node:9091/prometheus/api/v1/targets"
        fi
    done

    _health_fail_log
}

health_prometheus_repair()
{
    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        if ! is_remote_running $node prometheus || \
           ! $CURL -sf http://$node:9091/prometheus/-/healthy >/dev/null 2>&1 ; then
            remote_systemd_restart $node prometheus
        fi
    done
}

# ERR_CODE 3 is "up, but scraping nothing": a config or service-discovery problem that a
# restart does not fix, so auto-repairing it would just be a restart loop against a
# server that is answering fine. Leave it for the operator; the check keeps reporting it.
_health_prometheus_auto_repair()
{
    [ "$ERR_CODE" = "3" ] && return 0
    health_prometheus_repair
}

health_thanos_report()
{
    _health_report ${FUNCNAME[0]}
}

# Thanos exists only on an HA cluster -- config_prometheus gates both units on
# thanosEnabled = enabled && s_ha -- so on a single-control cluster there is nothing to
# check and nothing wrong.
#
# Unlike prometheus, thanos keeps /-/healthy and /-/ready at the root even though the
# querier runs with --web.route-prefix=/prometheus; only its API moves under the prefix.
# Measured on accept-3cc: :10904/-/ready 200, :10904/api/v1/stores 404,
# :10904/prometheus/api/v1/stores 200.
health_thanos_check()
{
    source hex_tuning $SETTINGS_TXT cubesys.ha
    if [ "$T_cubesys_ha" != "true" ] ; then
        DESCRIPTION="non-HA"
        _health_fail_log
        return 0
    fi

    local stores want=${#CUBE_NODE_CONTROL_HOSTNAMES[@]}
    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        if ! is_remote_running $node thanos-sidecar ; then
            ERR_CODE=1
            ERR_MSG+="thanos-sidecar on $node is not running\n"
            ERR_LOG="journalctl -n $ERR_LOGSIZE -u thanos-sidecar"
            continue
        fi
        if ! is_remote_running $node thanos-query ; then
            ERR_CODE=2
            ERR_MSG+="thanos-query on $node is not running\n"
            ERR_LOG="journalctl -n $ERR_LOGSIZE -u thanos-query"
            continue
        fi
        if ! $CURL -sf http://$node:10904/-/ready >/dev/null 2>&1 ; then
            ERR_CODE=3
            ERR_MSG+="thanos-query on $node doesn't respond\n"
            ERR_LOG="netstat -tunpl | grep 10904"
            continue
        fi
        # the store gateway is what makes anything past local prometheus retention
        # readable at all: without it the querier can only see what is still on disk
        if ! is_remote_running $node thanos-store ; then
            ERR_CODE=5
            ERR_MSG+="thanos-store on $node is not running\n"
            ERR_LOG="journalctl -n $ERR_LOGSIZE -u thanos-store"
            continue
        fi
        if ! $CURL -sf http://$node:10906/-/ready >/dev/null 2>&1 ; then
            ERR_CODE=6
            ERR_MSG+="thanos-store on $node doesn't respond\n"
            ERR_LOG="netstat -tunpl | grep 10906"
            continue
        fi
        # the whole point of thanos here is that a querier answers from every replica
        # rather than only its own; a querier that has lost its peers still passes every
        # probe above while silently serving one node's view of the cluster
        stores=$($CURL -sf http://$node:10904/prometheus/api/v1/stores 2>/dev/null \
                 | jq -r '[.data.sidecar[]? | select(.lastError == null)] | length' 2>/dev/null)
        if [ "${stores:-0}" -lt "$want" ] 2>/dev/null ; then
            ERR_CODE=4
            ERR_MSG+="thanos-query on $node sees ${stores:-0}/$want sidecars\n"
            ERR_LOG="$CURL -s http://$node:10904/prometheus/api/v1/stores"
        fi
    done

    # The compactor is a pacemaker singleton, so it is checked cluster-wide rather than
    # per node: exactly one instance must be running, anywhere. Two would corrupt the
    # bucket, none means retention and downsampling have silently stopped.
    local running=$(cmd -c -v "systemctl is-active thanos-compact" 2>/dev/null | grep -c "|0|active$")
    if [ "${running:-0}" -ne 1 ] ; then
        ERR_CODE=7
        ERR_MSG+="thanos-compact instances running: ${running:-0}, expected exactly 1\n"
        ERR_LOG="pcs status | grep -A2 thanos-compact"
    fi

    _health_fail_log
}

health_thanos_repair()
{
    source hex_tuning $SETTINGS_TXT cubesys.ha
    [ "$T_cubesys_ha" = "true" ] || return 0

    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        is_remote_running $node thanos-sidecar || remote_systemd_restart $node thanos-sidecar
        if ! is_remote_running $node thanos-query || \
           ! $CURL -sf http://$node:10904/-/ready >/dev/null 2>&1 ; then
            remote_systemd_restart $node thanos-query
        fi
        if ! is_remote_running $node thanos-store || \
           ! $CURL -sf http://$node:10906/-/ready >/dev/null 2>&1 ; then
            remote_systemd_restart $node thanos-store
        fi
    done

    # thanos-compact is pacemaker's, not ours. Restarting the unit directly would
    # either fight pacemaker or, worse, start a second compactor against the bucket
    # while pacemaker still believes its own instance is running. Ask pacemaker to
    # replace it instead, and only from one node.
    #
    # refresh, not cleanup: cleanup only forgets failed operations, and the resource's
    # failure-timeout ages those out after 60s. Once they have expired pacemaker is left
    # holding the last successful start and stops reporting the dead unit, so it shows
    # the compactor Started while no node runs it -- accept-3c_3p_5s sat that way for
    # hours, and eight cleanups changed nothing. refresh re-probes every node.
    local running=$(cmd -c -v "systemctl is-active thanos-compact" 2>/dev/null | grep -c "|0|active$")
    if [ "${running:-0}" -ne 1 ] && [ "x$HOSTNAME" = "x${CUBE_NODE_CONTROL_HOSTNAMES[0]}" ] ; then
        log_error "health_thanos_repair: ${running:-0} thanos-compact instances, expected 1, asking pacemaker to replace it"
        Quiet -n pcs resource refresh thanos-compact
    fi
}

# ERR_CODE 4 is "a peer's sidecar is not reachable" -- almost always a node that is down
# or still booting. Restarting the local querier does not bring a peer back, and during a
# roll it would restart a querier on every pass. The sidecar and querier faults (1-3) are
# local and do repair.
_health_thanos_auto_repair()
{
    [ "$ERR_CODE" = "4" ] && return 0
    health_thanos_repair
}

health_filebeat_report()
{
    _health_report ${FUNCNAME[0]}
}

health_filebeat_check()
{
    for node in "${CUBE_NODE_LIST_HOSTNAMES[@]}" ; do
        if ! is_remote_running $node filebeat ; then
            ERR_CODE=1
            ERR_MSG+="filebeat on $node is not running\n"
            ERR_LOG="journalctl -n $ERR_LOGSIZE -u filebeat"
        fi
    done

    _health_fail_log
}

health_filebeat_repair()
{
    for node in "${CUBE_NODE_LIST_HOSTNAMES[@]}" ; do
        if ! is_remote_running $node filebeat ; then
            remote_systemd_restart $node filebeat
        fi
    done
}

health_auditbeat_report()
{
    _health_report ${FUNCNAME[0]}
}

health_auditbeat_check()
{
    for node in "${CUBE_NODE_LIST_HOSTNAMES[@]}" ; do
        if ! is_remote_running $node auditbeat ; then
            ERR_CODE=1
            ERR_MSG+="auditbeat on $node is not running\n"
            ERR_LOG="journalctl -n $ERR_LOGSIZE -u auditbeat"
        fi
    done

    _health_fail_log
}

health_auditbeat_repair()
{
    for node in "${CUBE_NODE_LIST_HOSTNAMES[@]}" ; do
        if ! is_remote_running $node auditbeat ; then
            remote_systemd_restart $node auditbeat
        fi
    done
}


health_logstash_report()
{
    _health_report ${FUNCNAME[0]}
}

# Per-node probe for health_logstash_check. Prints the pipelines in pipelines.yml that
# logstash does not report RUNNING, and fails if there are any. A logstash that dies while it
# creates its pipelines is running to systemd for all but RestartSec of every cycle, so the
# unit state alone stays green through the whole crash loop. A start that has not crashed yet
# gets LOGSTASH_START_GRACE seconds to bring them up; it takes about a minute. One that wedges
# in GC instead never exits and stops answering, hence the short curl timeout.
LOGSTASH_PIPELINES_YML=/etc/logstash/pipelines.yml
LOGSTASH_START_GRACE=300
health_logstash_pipelines()
{
    local running id missing=
    running=$($CURL -s -m 10 http://127.0.0.1:9600/_health_report 2>/dev/null \
        | jq -r '.indicators.pipelines.indicators // {} | to_entries[]
                 | select(.value.details.status.state == "RUNNING") | .key' 2>/dev/null)
    for id in $(awk '$2 == "pipeline.id:" { print $3 }' $LOGSTASH_PIPELINES_YML) ; do
        grep -qxF -- "$id" <<< "$running" || missing+=" $id"
    done
    [ -n "$missing" ] || return 0

    local restarts=$(systemctl show logstash -p NRestarts --value)
    local age=$(ps -o etimes= -p "$(systemctl show logstash -p MainPID --value)" 2>/dev/null | tr -d ' ')
    if [ "${restarts:-0}" -eq 0 ] && [ "${age:-0}" -lt $LOGSTASH_START_GRACE ] ; then
        return 0
    fi

    echo "${missing# } (NRestarts=${restarts:-0})"
    return 1
}

health_logstash_check()
{
    local down
    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        if remote_run $node $HEX_SDK is_moderator_node >/dev/null 2>&1 ; then
            continue
        fi
        if ! is_remote_running $node logstash ; then
            ERR_CODE=1
            ERR_MSG+="logstash on $node is not running\n"
            ERR_LOG="journalctl -n $ERR_LOGSIZE -u logstash"
        elif ! down=$(remote_run $node $HEX_SDK health_logstash_pipelines) ; then
            ERR_CODE=2
            ERR_MSG+="logstash on $node is not running pipelines: $down\n"
            ERR_LOG="/var/log/logstash/logstash.log"
        fi
    done

    _health_fail_log
}

health_logstash_repair()
{
    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        if remote_run $node $HEX_SDK is_moderator_node >/dev/null 2>&1 ; then
            continue
        fi
        if ! is_remote_running $node logstash ; then
            remote_systemd_restart $node logstash
        fi
    done
}

health_opensearch-dashboards_report()
{
    _health_report ${FUNCNAME[0]}
}

# HTTP status of the node's own instance, asked over ssh since OpenSearch Dashboards
# listens on its loopback only; 000 when nothing answers
_health_dashboards_http()
{
    local code=$(remote_run $1 "curl -s -m 10 -o /dev/null -w '%{http_code}' http://127.0.0.1:5601/opensearch-dashboards/api/status")
    case "$code" in
        [0-9][0-9][0-9]) echo "$code" ;;
        *) echo 000 ;;
    esac
}

# With .kibana_1 present and no .kibana alias, every Dashboards waits forever for a
# migration that is not running. Prints the newest .kibana_N to point the alias back to.
# A first migration creates .kibana_1 and points the alias in the same second, so a
# .kibana_1 older than 10 minutes without the alias is not being migrated.
_health_dashboards_lost_alias()
{
    local url=${OPENSEARCH_URL:-http://localhost:9200}
    local created newest
    [ "$($CURL -s -m 10 -o /dev/null -w '%{http_code}' "$url/_alias/.kibana" 2>/dev/null)" = 404 ] || return 1
    [ "$($CURL -s -m 10 -o /dev/null -w '%{http_code}' "$url/.kibana" 2>/dev/null)" = 404 ] || return 1
    created=$($CURL -sf -m 10 "$url/_cat/indices/.kibana_1?h=creation.date" 2>/dev/null) || return 1
    case "$created" in
        ''|*[!0-9]*) return 1 ;;
    esac
    [ "$created" -lt $((($(date +%s) - 600) * 1000)) ] || return 1
    newest=$($CURL -sf -m 10 "$url/_cat/indices/.kibana_*?h=index" 2>/dev/null | grep -E '^\.kibana_[0-9]+$' | sort -t_ -k2 -n | tail -1)
    [ -n "$newest" ] || return 1
    echo "$newest"
}

health_opensearch-dashboards_check()
{
    local code
    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        if ! is_remote_running $node opensearch-dashboards ; then
            ERR_CODE=1
            ERR_MSG+="opensearch-dashboards on $node is not running\n"
            ERR_LOG="journalctl -n $ERR_LOGSIZE -u opensearch-dashboards"
        fi
        code=$(_health_dashboards_http "$node")
        if [ "$code" = 000 ] ; then
            ERR_CODE=2
            ERR_MSG+="opensearch-dashboards on $node doesn't respond\n"
            ERR_LOG="netstat -tunpl | grep 5601"
        elif [ "$code" != 200 ] ; then
            ERR_CODE=3
            ERR_MSG+="opensearch-dashboards on $node is not ready (HTTP $code)\n"
            ERR_LOG="/var/log/opensearch-dashboards/opensearch-dashboards.log"
        fi
    done

    _health_fail_log
}

# Restarts Dashboards on every control where it is stopped or does not answer.
_health_dashboards_restart_repair()
{
    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        if ! is_remote_running $node opensearch-dashboards ; then
            remote_systemd_restart $node opensearch-dashboards
        fi
        if [ "$(_health_dashboards_http "$node")" = 000 ] ; then
            remote_systemd_restart $node opensearch-dashboards
        fi
    done
}

# Points a lost .kibana alias back to the newest .kibana_N; does nothing when the
# alias is not lost (see _health_dashboards_lost_alias).
_health_dashboards_alias_repair()
{
    local url=${OPENSEARCH_URL:-http://localhost:9200}
    local index reply waited
    index=$(_health_dashboards_lost_alias) || return 0
    log_error "opensearch-dashboards lost the .kibana alias, pointing it back to $index"
    reply=$($CURL -s -m 30 -X POST -H 'Content-Type: application/json' \
        -d "{\"actions\":[{\"add\":{\"index\":\"$index\",\"alias\":\".kibana\"}}]}" \
        "$url/_aliases" 2>/dev/null)
    if ! echo "$reply" | jq -e '.acknowledged == true' >/dev/null 2>&1 ; then
        log_error "opensearch-dashboards failed to restore the .kibana alias: $reply"
        return 1
    fi
    # Adding the alias alone leaves running instances waiting. Restart one to
    # migrate the index if it needs to; the others follow without a restart.
    remote_systemd_restart $HOSTNAME opensearch-dashboards
    for ((waited=0; waited<120; waited+=5)) ; do
        if [ "$(_health_dashboards_http "$HOSTNAME")" = 200 ] ; then
            opensearch_ops_reqid_search >/dev/null 2>&1
            return 0
        fi
        sleep 5
    done
    log_error "opensearch-dashboards on $HOSTNAME is not ready 120s after restoring the .kibana alias"
    return 1
}

health_opensearch-dashboards_repair()
{
    _health_dashboards_restart_repair
    _health_dashboards_alias_repair
}

_health_opensearch-dashboards_auto_repair()
{
    # Codes 1 and 2 keep having no auto repair; only one control acts.
    if [ "$ERR_CODE" = 3 ] && [ "$HOSTNAME" = "${CUBE_NODE_CONTROL_HOSTNAMES[0]}" ] ; then
        _health_dashboards_alias_repair
    else
        return 0
    fi
}

_health_neutron_deep_repair()
{
    # OVN DBs location: non-HA -> /var/lib/ovn/, HA -> /etc/ovn/
    cmd -c "rm -f /etc/ovn/ovnnb_db.db /etc/ovn/ovnsb_db.db /var/lib/ovn/ovnnb_db.db /var/lib/ovn/ovnsb_db.db"
    cmd rm -f /etc/openvswitch/conf.db
    Quiet -n $HEX_SDK health_neutron_repair
}

_health_datapipe_deep_repair()
{
    # This wipes+rebuilds the datapipe, so gate it behind a cooldown to avoid
    # thrashing a stack that is still converging after boot. "now" skips the gate.
    local _dp_marker=${_DP_DEEP_MARK:-/run/cube_datapipe_deep_repair.ts} _dp_cooldown=900
    local _dp_now _dp_last
    _dp_now=$(date +%s)
    if [ "${1:-}" = "now" ] ; then
        :
    elif [ -f "$_dp_marker" ] ; then
        _dp_last=$(cat "$_dp_marker" 2>/dev/null) ; [ -n "$_dp_last" ] || _dp_last=0
        if [ $((_dp_now - _dp_last)) -lt $_dp_cooldown ] ; then
            return 0   # in cooldown: let the datapipe finish converging, don't thrash
        fi
    else
        echo "$_dp_now" > "$_dp_marker" 2>/dev/null
        return 0       # first call this boot: seed the timer, give it time to converge
    fi
    echo "$_dp_now" > "$_dp_marker" 2>/dev/null

    cmd -c systemctl stop zookeeper kafka logstash influxdb telegraf
    Quiet -n sleep 10
    cmd -c "rm -rf /tmp/zookeeper/* /var/lib/kafka/* /var/lib/logstash/*"

    cmd -c  systemctl stop zookeeper kafka logstash influxdb telegraf
    Quiet -n sleep 10
    cmd -c  rm -rf /tmp/zookeeper/* /var/lib/kafka/* /var/lib/logstash/*

    cmd -c  systemctl reset-failed
    cmd -c  $HEX_CFG bootstrap kafka
    # a node bootstrapped before the quorum formed may have lost its broker
    cmd -c  systemctl start zookeeper kafka
    cmd -c  $HEX_CFG bootstrap logstash
    local _dp_i
    for _dp_i in $(seq 9) ; do
        _health_datapipe_up && break
        sleep 10
    done
    Quiet -n $HEX_CFG update_kafka_topics
    cmd -c  systemctl reset-failed
    cmd -c  systemctl start influxdb telegraf
    cmd -c  systemctl restart httpd
    # octavia's jobboard sessions predate the wipe: zookeeper refuses them
    if systemctl -q is-active octavia-worker && grep -qs '^jobboard_backend_driver *= *zookeeper' /etc/octavia/octavia.conf ; then
        cmd -c  systemctl restart octavia-worker
    fi
}

health_hypervisor_check()
{
    [ `cmd "[ -e $CUBE_DONE ] && echo 0" | wc -l` -eq ${#CUBE_NODE_LIST_HOSTNAMES[@]} ] || return 1
    local max=10
    for node in "${CUBE_NODE_COMPUTE_HOSTNAMES[@]}" ; do
        local srv=
        if ! is_remote_running $node libvirtd ; then
            srv=libvirtd
        elif ! is_remote_running $node openstack-nova-compute ; then
            srv=openstack-nova-compute
        fi
        [ -n "$srv" ] || continue

        # Only control node with VIP takes actions
        if [ $(pcs status 2>/dev/null | awk '/IPaddr2/{print $5}') = $(hostname) ] ; then
            for cnt in $(seq $max) ; do
                echo "Failed to run $srv on node: $node ($cnt)"
                if remote_systemd_restart $node $srv ; then
                    sleep 5
                fi
                if is_remote_running $node $srv ; then
                    echo "On $node $srv is successfully restarted"
                    break
                fi
            done
            if [ $cnt -ge $max ] ; then
                echo "Ceph entering maintenance mode to avoid data reblancing"
                $HEX_SDK ceph_enter_maintenance
                echo "Stopping server instances on node: $node"
                remote_run $node reboot || true

                while ping -c 1 $node >/dev/null ; do
                    echo "Waiting for cluster to detect problematic node: $node"
                    sleep 10
                done

                sleep 30 && $OPENSTACK server list --long || true

                if $HEX_SDK os_post_failure_host_evacuation $node | grep "still in use" ; then
                    sleep 60
                    $HEX_SDK os_post_failure_host_evacuation $node
                fi
                echo "Evacuating server instances from $node"
                break
            fi
        fi
    done
}

health_nodelist_report()
{
    _health_report ${FUNCNAME[0]}
}

health_nodelist_check()
{
    local thisnode="$CUBE_NODE_LIST_JSON"
    for node in "${CUBE_NODE_LIST_HOSTNAMES[@]}" ; do
        local nextnode=$(remote_run $node "cubectl node list -j")
        if [ "x$thisnode" != "x$nextnode" ] ; then
            ERR_CODE=1
            ERR_MSG+="$nextnode\n"
            ERR_LOG="cubectl node list"
        fi
    done

    ERR_MSG+="$thisnode\n"
    _health_fail_log
}

health_mongodb_report()
{
    ERR_MSG+="`$MONGODB_LOCAL --quiet --eval 'rs.status().members.map(member => ({name: member.name, health: member.health, stateStr: member.stateStr, lastHeartbeatMessage: member.lastHeartbeatMessage, syncSourceHost: member.syncSourceHost, uptime: member.uptime}))'`\n"
    _health_report ${FUNCNAME[0]}
}

health_mongodb_check()
{
    # Ask this node's own mongod. Through the replica set the shell needs a primary, so while
    # there is none (an election, or a lost quorum) every running member read as not running
    # (code 1), and code 1's repair restarted the members that were fine.
    # check the mongodb ping-pong
    local is_connected="$($MONGODB_LOCAL --quiet --eval 'db.adminCommand("ping").ok' 2>/dev/null)"
    # check the mongodb quorum status which will impact the read/write operation
    local primary_count="$($MONGODB_LOCAL --quiet --eval 'rs.status().members.filter(member => member.stateStr === "PRIMARY").length' 2>/dev/null)"
    # check the overall node status between the registered nodes and the actual nodes
    # a mongod removed from the replica set still runs and answers the ping, but its rs.status()
    # fails with InvalidReplicaSetConfig, counted as 0 here
    local node_total=${#CUBE_NODE_CONTROL_HOSTNAMES[@]}
    local registered_node_count="$($MONGODB_LOCAL --quiet --eval 'try { rs.status().members.length } catch (e) { if (e.codeName !== "InvalidReplicaSetConfig") throw e; 0 }' 2>/dev/null)"
    # check if any node is unavailable
    # the case here usually means the read/write is fine for whole cluster,
    # just some nodes are not reachable but which will not impact the cluster quorum
    local unavailable_count="$($MONGODB_LOCAL --quiet --eval 'rs.status().members.filter(member => member.stateStr === "(not reachable/healthy)").length' 2>/dev/null)"

    ERR_LOG="journalctl -n $ERR_LOGSIZE -u mongodb"
    if [ $? -ne 0 -o -z "$is_connected" ] ; then
        ERR_CODE=1
        ERR_MSG+="mongodb is not running\n"
    elif [ ${is_connected:-0} -ne 1 ] ; then
        ERR_CODE=1
        ERR_MSG+="mongodb can be accessed, but basic functions are not working properly\n"
    elif [ "$registered_node_count" == "0" ] ; then
        ERR_CODE=6
        ERR_MSG+="mongodb is running, but this node is not a member of the replica set\n"
    elif [ ${primary_count:-0} -eq 0 ] ; then
        ERR_CODE=2
        ERR_MSG+="mongodb quorum is lost, writes are blocked\n"
    elif [ ${node_total:-0} -ne ${registered_node_count:-0} ] ; then
        ERR_CODE=3      
        ERR_MSG+="$registered_node_count/$node_total nodes are online\n"
    elif [ ${unavailable_count:-0} -gt 0 ] ; then
        ERR_CODE=4
        ERR_MSG+="$unavailable_count nodes are unavailable\n"
    else
        $MONGODB_LOCAL --quiet --eval 'JSON.stringify(db.getSiblingDB("admin").getUser("admin"))' 2>/dev/null | jq -r '.roles[].role' | grep -q "readWriteAnyDatabase"
        local could_read_write_db=$?
        if [ ${could_read_write_db:-0} -ne 0 ] ; then
            ERR_CODE=5
            ERR_MSG+="user admin could not read write mongodb"
        fi
    fi

    _health_fail_log
}

_health_mongodb_auto_repair()
{
    # notice:
    # code 3:     it's not repairable automatically because the case might be caused by multiple reasons
    #             during cube.cos installation or migration, so the repair process is not deterministic
    #
    # true_fail:  when this value is not zero, it means the previous repair process was continuously unsuccessful.
    #             therefore, it is better not to perform any auto-repair until the issue is investigated and fixed manually.
    # auto repair for the cases like:
    # code 1: this node's mongodb is not running well
    # code 2: mongodb quorum is lost, but the database can still be read
    # code 4: mongodb quorum is fine, but some nodes are not reachable
    # code 5: user admin needs role readWriteAnyDatabase
    # code 6: this node's mongodb runs, but it is not a member of the replica set
    #
    # Only the members that are down get restarted: the other members run this check too and
    # look after themselves. Restarting a healthy member forces an election when it is the
    # primary, and holds up the one under way when there is none.

    if [ "$ERR_CODE" == "1" -o "$ERR_CODE" == "6" ] ; then
        # restart_mongodb also adds this node back to the replica set when it is not a member
        $HEX_SDK mongodb_repair_keyfile_ownership
        $HEX_CFG restart_mongodb
    elif [ "$ERR_CODE" == "2" -o "$ERR_CODE" == "4" ] ; then
        # restart the members this node cannot reach; with none, an election is under way
        result="$($MONGODB_LOCAL --quiet --eval 'rs.status().members.filter(member => member.stateStr === "(not reachable/healthy)").map(member => member.name).join(" ")')"
        IFS=' ' read -r -a unavailable_nodes <<< "$result"
        for node in "${unavailable_nodes[@]}"; do
            hostname="$(echo "$node" | sed 's/:.*//')"
            remote_run "$hostname" "${HEX_SDK} mongodb_repair_keyfile_ownership"
            remote_run "$hostname" "${HEX_CFG} restart_mongodb"
        done
    elif [ "$ERR_CODE" == "5" ] ; then
        # code 5: user admin needs role readWriteAnyDatabase
        $HEX_SDK mongodb_add_read_write_role
    fi
}

health_mongodb_repair()
{
    cmd $HEX_SDK mongodb_repair_keyfile_ownership
    cmd $HEX_CFG restart_mongodb
    Quiet -n $HEX_SDK mongodb_add_read_write_role
}

health_node_report()
{
    printf "+%12s+%7s+%15s+%15s+\n" | tr " " "-"
    printf "| %-10s | %5s | %13s | %13s |\n" "" " CPU " "     Disk    " "    Memory   "
    printf "+%12s+%7s+%7s+%7s+%7s+%7s+\n" | tr " " "-"
    printf "| %-10s | %5s | %5s | %5s | %5s | %5s |\n" "Host" "Usage" "Usage" "Avail" "Usage" "Avail"
    printf "+%12s+%7s+%7s+%7s+%7s+%7s+\n" | tr " " "-"
    for node in "${CUBE_NODE_LIST_HOSTNAMES[@]}" ; do
        if ping -c 1 -w 1 $node >/dev/null ; then
            local cpu_usage=$(remote_run $node top -bn1 | grep "Cpu(s)" | sed "s/.*, *\([0-9.]*\)%* id.*/\1/" | awk '{print 100 - $1"%"}')
            local disk_usage=$(remote_run $node df -h | awk '/ \/$/{print $5}')
            local disk_avail=$(remote_run $node df -h | awk '/ \/$/{print $4}')
            local mem_total_bytes=$(remote_run $node free | awk '/Mem/{print $2}')
            local mem_used_bytes=$(remote_run $node free | awk '/Mem/{print $3}')
            local mem_avail=$(remote_run $node free -h | awk '/Mem/{print $7}')
            printf "| %-10s | %5s | %5s | %5s | %5s | %5s |\n" $node "$cpu_usage" "$disk_usage" "$disk_avail" "$(( mem_used_bytes * 100 / mem_total_bytes ))%" "$mem_avail"
        fi
    done
    printf "+%12s+%7s+%7s+%7s+%7s+%7s+\n" | tr " " "-"
}

health_log_dump()
{
    local component=$1
    local n_from_last=${2:-1}
    local s3_log=$(_event_records health 10 "component=${component:-NOSUCHCOMPONENT}" | jq -r '.[].log' | grep -o "s3://log/.*" | sed -n ${n_from_last}p)

    if [ "x$s3_log" != "x" ] ; then
        $HEX_SDK os_s3_object_get admin $s3_log /tmp/$s3_log
        cat /tmp/$s3_log
        rm -f /tmp/$s3_log
    fi
}

health_log_detail()
{
    local component=$1
    local n_from_last=${2:-1}

    [ $n_from_last -ge 1 ] || Error "invalid index $n_from_last"
    local record=$(_event_records health $n_from_last "component=$component" | jq -c ".[$((n_from_last - 1))] // empty")
    [ -n "$record" ] || return 0
    if [ "$FORMAT" = "json" ] ; then
        _event_print health detail <<<"[$record]"
    else
        echo -n "$(date -d "$(jq -r .time <<<"$record")") - "
        jq -r .detail <<<"$record" | tr ";" "\n"
    fi
}

_health_log_purge()
{
    # a log lives as long as the health record that names it
    local duration_days=$($MONGODB --quiet --eval 'print(db.getSiblingDB("events").health.getIndexes().find(i => i.name == "time_ttl").expireAfterSeconds / 86400)' 2>/dev/null)
    [[ "$duration_days" =~ ^[1-9][0-9]*$ ]] || Error "duration_days: $duration_days"

    $HEX_SDK os_s3_list admin log | while read -r line; do
        createDate=$(echo $line | awk {'print $1" "$2'})
        createDate=$(date -d"$createDate" +%s)
        keepDate=$(date --date "${duration_days} days ago" +%s)
        if [ $createDate -lt $keepDate ] ; then
            fileName=$(echo $line | awk {'print $4'})
            [ "x$fileName" = "x" ] || $HEX_SDK os_s3_object_delete admin $fileName
        fi
    done
}

# Boot-end catch-up, run once by the master after every node is ready. On a cold
# boot the master commits alone (peers wait for its bootstrap marker), so start
# steps needing peers fail there and nothing retries them. Finishes those steps
# with the actions the health repairs use; runs regardless of cube_repair_optout.
# Bounded by $1 seconds (default 600), idempotent, logs every action.
_health_late_log()
{
    echo "late-start: $*"
    logger -t late-start "$*" 2>/dev/null
    return 0
}

# hosts whose cinder-backup is enabled but reported down
_health_late_backup_down()
{
    $OPENSTACK volume service list -f json 2>/dev/null \
        | jq -r '.[] | select(.Binary == "cinder-backup" and .Status == "enabled" and .State == "down") | .Host' 2>/dev/null \
        | sed 's/@.*//' | sort -u
}

health_late_start_sweep()
{
    local deadline=$((SECONDS + ${1:-600}))
    local ERR_MSG= node

    # sampled now, acted on later: a backup down in both samples is not just starting
    local backup_down=$(_health_late_backup_down) backup_t0=$SECONDS

    # etcd-watch (health etcd code 3/4), only once etcd has full quorum
    local total=$($ETCDCTL member list 2>/dev/null | wc -l)
    local online=$($ETCDCTL endpoint health --cluster 2>/dev/null | grep -c "is healthy")
    if [ "$total" -gt 0 ] && [ "$online" = "$total" ] ; then
        local watch_down=() behind=()
        _health_etcd_watch_scan
        if [ ${#watch_down[@]} -gt 0 -o ${#behind[@]} -gt 0 ] ; then
            _health_late_log "etcd-watch down on [${watch_down[*]}], behind on [${behind[*]}]: start + tuning apply"
            _health_etcd_watch_repair "${watch_down[@]}" "${behind[@]}"
        else
            _health_late_log "etcd-watch ok"
        fi
    else
        _health_late_log "etcd $online/$total healthy: etcd-watch left to retry on its own"
    fi

    # ceph mgr dashboard (health ceph_mgr code 5)
    local active=$($CEPH mgr stat -f json 2>/dev/null | jq -r '.active_name // empty')
    local port=7442
    grep -q "ha = false" $SETTINGS_TXT 2>/dev/null && port=7443
    if [ -z "$active" ] ; then
        _health_late_log "no active ceph-mgr: dashboard skipped"
    elif timeout 5 curl -sIk https://${active}:${port}/ceph/ 2>/dev/null | grep -q "200 OK" ; then
        _health_late_log "ceph dashboard ok on $active"
    else
        _health_late_log "ceph dashboard not serving on $active: bouncing module"
        $HEX_SDK ceph_mgr_dashboard_ensure && _health_late_log "ceph dashboard serving" \
            || _health_late_log "ceph dashboard still not serving"
    fi

    # nfs-ganesha is brought up by the cephfs deferred bring-up; report only
    local ganesha_down=$(cmd -cv "systemctl show -p SubState nfs-ganesha" 2>/dev/null | grep -v "SubState=running" | cut -d"|" -f1 | xargs)
    [ -z "$ganesha_down" ] || _health_late_log "nfs-ganesha not running on [$ganesha_down] (not handled here)"

    # cinder-backup (health cinder code 5): its swift backend gives up for good on
    # a 503, so restart only once swift answers through the VIP
    if [ -z "$backup_down" ] ; then
        _health_late_log "cinder-backup ok"
        return 0
    fi
    local swift="http://$(shared_id):8890/info"
    until [ "$(timeout 10 curl -s -o /dev/null -w '%{http_code}' $swift 2>/dev/null)" = "200" ] ; do
        if [ $SECONDS -ge $deadline ] ; then
            _health_late_log "swift $swift not answering: cinder-backup left down on [$(echo $backup_down)]"
            return 1
        fi
        sleep 10
    done
    local wait=$((backup_t0 + 60 - SECONDS))
    [ $wait -le 0 ] || sleep $wait
    local still=$(comm -12 <(echo "$backup_down") <(_health_late_backup_down))
    for node in $still ; do
        if is_sshable $node ; then
            _health_late_log "cinder-backup down on $node: restarting"
            remote_systemd_restart $node openstack-cinder-backup
        else
            _health_late_log "cinder-backup down on $node: not sshable, skipped"
        fi
    done
    [ -n "$still" ] || _health_late_log "cinder-backup recovered on its own"
    return 0
}
