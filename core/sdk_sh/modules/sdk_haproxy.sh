# CUBE SDK

# PROG must be set before sourcing this file
if [ -z "$PROG" ] ; then
    echo "Error: PROG not set" >&2
    exit 1
fi

haproxy_stats()
{
    echo "show stat" | nc -U $1 | cut -d "," -f 1,2,37  | column -s, -t | grep -v "BACKEND\|FRONTEND"
}

# --- Take a node out of the backends around its reboot in a roll ------------
# Runs on every control node, against the haproxys running there: haproxy-ha (VIP
# holder only) and the local one. Runtime state only, haproxy forgets it when it
# restarts, so the node is also noted under $HAPROXY_DRAIN_DIR: haproxy_node_reapply
# repeats it when haproxy-ha starts here (haproxy-ha.service) and on each tick of the
# roll watchdog. /run, so a reboot forgets it too.
HAPROXY_SOCK_DIR=${HAPROXY_SOCK_DIR:-/run/haproxy}
HAPROXY_DRAIN_DIR=${HAPROXY_DRAIN_DIR:-/run/cube_haproxy_drain}

_haproxy_ctl() { echo "$2" | timeout 5 nc -U "$HAPROXY_SOCK_DIR/$1" 2>/dev/null ; }

_haproxy_socks()
{
    local s
    for s in admin.sock admin-local.sock ; do
        # a stopped haproxy leaves its socket behind
        [ -S "$HAPROXY_SOCK_DIR/$s" ] && _haproxy_ctl $s "show info" | grep -q '^Pid:' && echo $s
    done
}

# The servers of node $2 behind socket $1, one per line:
# <backend>/<server> <op_state> <admin_state> <other usable servers> <sessions> <primary> <port> <agent_port>
# primary: an active server whose peers are "backup" (galera, mongodb)
_haproxy_node_servers()
{
    _haproxy_ctl $1 "show servers state; show stat" | awk -v ip="$2" '
        /^#/ { next }
        /,/  { n = split($0, f, ",") ; k = f[1] "/" f[2]
               if (n > 21) { scur[k] = f[5] ; act[k] = f[20] ; if (f[21] == 1) bck[f[1]] = 1 }
               next }
        NF >= 19 { k = $2 "/" $4
               if ($5 == ip) { mine[k] = $2 ; op[k] = $6 ; adm[k] = $7 ; port[k] = $19 ; aport[k] = $25 }
               else if (($6 == 1 || $6 == 2) && $7 == 0 && $8 > 0) others[$2]++ }
        END  { for (k in mine) print k, op[k], adm[k], others[mine[k]]+0, scur[k]+0,
                                     (act[k] == 1 && bck[mine[k]]) ? 1 : 0, port[k]+0, aport[k]+0 }'
}

# Set servers $3... behind socket $1 to state $2.
_haproxy_set_state()
{
    local sock=$1 state=$2 k cmds="" ; shift 2
    for k in "$@" ; do cmds="${cmds}set server $k state $state;" ; done
    [ -z "$cmds" ] || _haproxy_ctl $sock "$cmds" >/dev/null
}

# haproxy_node_drain <host> <mgmt ip>
# New connections go to the other nodes at once; what is still open after
# ROLLING_LB_DRAIN_SECS is cut (maint), while the client can still reconnect
# cleanly. A primary goes straight to maint, so its backup never writes next to it.
# A backend with no other usable server is left alone.
haproxy_node_drain()
{
    local host=$1 ip=$2
    [ -n "$host" ] && [ -n "$ip" ] || return 1
    haproxy_node_undrain   # an earlier node's leftover
    (
        flock -w 60 9 || exit 1
        rm -rf "$HAPROXY_DRAIN_DIR" ; mkdir -p "$HAPROXY_DRAIN_DIR"
        echo "$host $ip" > "$HAPROXY_DRAIN_DIR/node"
        socks=$(_haproxy_socks)
        for s in $socks ; do
            # an admin state somebody else set (adm != 0) is not ours to change
            _haproxy_node_servers $s $ip | awk '$3 == 0 && $4 > 0 {print $1, $6}' > "$HAPROXY_DRAIN_DIR/$s"
            _haproxy_set_state $s drain $(awk '$2 == 0 {print $1}' "$HAPROXY_DRAIN_DIR/$s")
        done
        deadline=$(( $(date +%s) + ${ROLLING_LB_DRAIN_SECS:-20} ))
        while : ; do
            open=0
            for s in $socks ; do
                n=$(_haproxy_node_servers $s $ip | awk 'NR == FNR {ours[$1] = !$2 ; next} ours[$1] {n += $5} END {print n+0}' "$HAPROXY_DRAIN_DIR/$s" -)
                open=$(( open + n ))
            done
            [ $open -eq 0 ] || [ $(date +%s) -ge $deadline ] && break
            sleep 1
        done
        for s in $socks ; do
            _haproxy_set_state $s maint $(cut -d' ' -f1 "$HAPROXY_DRAIN_DIR/$s")
            log_info "haproxy: $host out of $(grep -c . "$HAPROXY_DRAIN_DIR/$s") backend(s) behind $s"
        done
        [ $open -eq 0 ] || log_info "haproxy: $open connection(s) to $host still open after the grace, cut"
        exit 0
    ) 9>"$HAPROXY_DRAIN_DIR.lock"
}

# Repeat the noted drain after a haproxy (re)start, without the grace: the node is
# going down or away. Gives a backend its server back if no other can serve it.
haproxy_node_reapply()
{
    [ -e "$HAPROXY_DRAIN_DIR/node" ] || return 0
    (
        flock -w 10 9 || exit 1
        read -r host ip 2>/dev/null < "$HAPROXY_DRAIN_DIR/node" || exit 0
        # a note no roll came back for must not hold a healthy node out
        age=$(( $(date +%s) - $(stat -c %Y "$HAPROXY_DRAIN_DIR/node") ))
        [ $age -lt ${ROLLING_LB_DRAIN_TTL:-7200} ] || exit 0
        for s in $(_haproxy_socks) ; do
            rows=$(_haproxy_node_servers $s $ip)
            add=$(echo "$rows" | awk '$3 == 0 && $4 > 0 {print $1, $6}')
            if [ -n "$add" ] ; then
                printf '%s\n' "$add" | sort -u - "$HAPROXY_DRAIN_DIR/$s" -o "$HAPROXY_DRAIN_DIR/$s" 2>/dev/null ||
                    echo "$add" > "$HAPROXY_DRAIN_DIR/$s"
                _haproxy_set_state $s maint $(echo "$add" | cut -d' ' -f1)
                log_info "haproxy: $host out of $(echo "$add" | grep -c .) backend(s) behind $s again"
            fi
            [ -e "$HAPROXY_DRAIN_DIR/$s" ] || continue
            _haproxy_set_state $s ready $(echo "$rows" | awk 'NR == FNR {ours[$1] = 1 ; next} ours[$1] && $3 != 0 && $4 == 0 {print $1}' "$HAPROXY_DRAIN_DIR/$s" -)
        done
        exit 0
    ) 9>"$HAPROXY_DRAIN_DIR.lock"
}

# True if <ip>:<port> accepts and, where the server has an agent port, the agent
# says "up" (galera-check: this node is Synced).
_haproxy_server_answers()
{
    timeout 3 bash -c "</dev/tcp/$1/$2" 2>/dev/null || return 1
    [ "${3:-0}" -gt 0 ] || return 0
    echo agent | timeout 8 nc "$1" "$3" 2>/dev/null | grep -qx 'up'
}

# Give the drained node its place back. Leaving maint, haproxy takes a server for
# UP until a check fails, so the servers wait in "drain" (checked, no traffic) for
# one check round first; from "ready" on haproxy's own checks decide, so this is
# safe for a node that is still down. That round would cut a primary's backup
# sessions once more, so a primary that answers goes straight to ready.
haproxy_node_undrain()
{
    [ -d "$HAPROXY_DRAIN_DIR" ] || return 0
    (
        flock -w 60 9 || exit 1
        read -r host ip 2>/dev/null < "$HAPROXY_DRAIN_DIR/node" || { rm -rf "$HAPROXY_DRAIN_DIR" ; exit 0 ; }
        socks=$(_haproxy_socks) ; wait=0 ; left=0
        for s in $socks ; do
            [ -s "$HAPROXY_DRAIN_DIR/$s" ] || continue
            while read -r k op adm others scur primary port aport ; do
                [ "$adm" != 0 ] && grep -q "^$k " "$HAPROXY_DRAIN_DIR/$s" || continue
                if [ "$primary" = 1 ] && _haproxy_server_answers $ip $port $aport </dev/null ; then
                    _haproxy_set_state $s ready $k </dev/null
                else
                    _haproxy_set_state $s drain $k </dev/null ; wait=1
                fi
            done <<< "$(_haproxy_node_servers $s $ip)"
        done
        # inter 2s + timeout check 3s, twice
        [ $wait -eq 0 ] || sleep ${ROLLING_LB_CHECK_SECS:-8}
        for s in $socks ; do
            [ -s "$HAPROXY_DRAIN_DIR/$s" ] || continue
            for _try in 1 2 3 ; do
                held=$(_haproxy_node_servers $s $ip | awk 'NR == FNR {ours[$1] = 1 ; next} ours[$1] && $3 != 0 {print $1}' "$HAPROXY_DRAIN_DIR/$s" -)
                [ -n "$held" ] || break
                _haproxy_set_state $s ready $held
            done
            [ -z "$held" ] || { left=1 ; log_warning "haproxy: $host still out of these backends behind $s:" $held ; }
        done
        [ $left -eq 0 ] || exit 1
        rm -rf "$HAPROXY_DRAIN_DIR"
        log_info "haproxy: $host back in its backends"
        exit 0
    ) 9>"$HAPROXY_DRAIN_DIR.lock"
}
