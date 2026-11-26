#!/bin/bash
#
# Unit test for _health_named_rndc(), health_designate_check() and
# _health_designate_auto_repair() in ../modules/sdk_health.sh, covering #2271:
# a named that ran out of sockets kept running, refused rndc and answered SERVFAIL
# to everything it had to forward, and the check passed because it only asked
# whether the unit was running. Also covers #2394: a named that answers rndc but
# forwards to other servers than net.dns names, found by comparing the forwarders
# in named.conf with net.dns (health_named_forwarders, _health_named_forward).
#
# Self-contained: extracts the functions, stubs the cluster calls, and puts a fake
# rndc, dig and ssh on PATH (run through the real timeout), so it needs no cluster.
#
# Sections 20 and 21 are negative controls against the check before each fix
# (437a9055, ac8c4aa5). Each is skipped when its git object is not available.
#
#   Run: bash test_sdk_health_designate_named.sh   (exit 0 = pass)
#
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="$DIR/../modules/sdk_health.sh"

extract() { awk -v fn="^$1\\\\(\\\\)" '$0 ~ fn {f=1} f{print} f&&/^}/{exit}' "$2"; }

load() { # load <file> <function>...
    local src=$1 fn
    shift
    for fn in "$@"; do
        eval "$(extract "$fn" "$src")"
        [ "$(type -t "$fn")" = function ] || { echo "FAIL: $fn not extracted from $src"; exit 1; }
    done
}
load "$SRC" _health_named_rndc _health_named_forward health_designate_check _health_designate_auto_repair

T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

# #2394: health_named_forwarders runs on each control over ssh. A fake ssh on PATH (so the real
# timeout can run it) runs it from this file, with /etc/named.conf pointed at $T/named.<node> and
# hex_tuning's net.dns at $T/tuning.<node>; $T/ssh.<node> = down makes the ssh fail.
extract health_named_forwarders "$SRC" \
    | sed -e "s|/etc/named.conf|$T/named.\$PROBE_NODE|" \
          -e "s|/usr/sbin/hex_tuning /etc/settings.txt net.dns|$T/tuning.\$PROBE_NODE|" > "$T/probe.sh"
grep -q "^health_named_forwarders()" "$T/probe.sh" || { echo "FAIL: health_named_forwarders not extracted"; exit 1; }
grep -q "$T/tuning" "$T/probe.sh" || { echo "FAIL: net.dns read not redirected"; exit 1; }

# fake rndc: answers per server address from $T/rndc.<addr> (ok | reset | badkey | hang) and logs its argv
mkdir -p "$T/bin"
cat > "$T/bin/rndc" <<'EOF'
#!/bin/bash
echo "$*" >> "$RNDC_T/rndc.log"
srv=
while [ $# -gt 0 ] ; do [ "$1" = "-s" ] && srv=$2 ; shift ; done
case "$(cat "$RNDC_T/rndc.$srv" 2>/dev/null || echo refused)" in
    ok)    printf 'version: BIND 9.20.30\nserver is up and running\n' ;;
    reset) echo "rndc: recv failed: connection reset" >&2 ; exit 1 ;;
    badkey) printf '%s\n' 'rndc: connection to remote host closed.' '* This may indicate that the' \
                '* remote server is using an older' '* or the key is invalid.' >&2 ; exit 1 ;;
    hang)  sleep 5 ;;
    *)     echo "rndc: connect failed: $srv#953: connection refused" >&2 ; exit 1 ;;
esac
EOF
chmod +x "$T/bin/rndc"

# fake dig: only logs, so a test can show the check looks nothing up
cat > "$T/bin/dig" <<'EOF'
#!/bin/bash
echo "$*" >> "$RNDC_T/dig.log"
exit 9
EOF
cat > "$T/bin/ssh" <<'EOF'
#!/bin/bash
echo "ssh $*" >> "$RNDC_T/ssh.log"
node=
while [ $# -gt 0 ] ; do case "$1" in -n) ;; root@*) node=${1#root@} ; shift ; break ;; esac ; shift ; done
case "$(cat "$RNDC_T/ssh.$node" 2>/dev/null)" in
    down) exit 255 ;;
    old)  echo "$2: unknown command" ; exit 1 ;;
esac
shift    # $HEX_SDK
PROBE_NODE=$node
. "$RNDC_T/probe.sh"
"$@"
EOF
chmod +x "$T/bin/dig" "$T/bin/ssh"
export RNDC_T=$T PATH="$T/bin:$PATH"
HEX_SDK=hex_sdk
shared_id() { echo 10.9.9.9 ; }
timeout() { echo "timeout $1 $2" >> "$T/timeout.log" ; command timeout "$@" ; }

SRVSTO=1
ERR_LOGSIZE=200
stale_api_check_repair() { :; }
API_OK=1
_health_api_reachable() { [ "$API_OK" = "1" ]; }
SVC_LIST=""
fake_openstack() { [ -n "$SVC_LIST" ] && printf '%b' "$SVC_LIST"; return 0; }
OPENSTACK=fake_openstack

# STOPPED holds "<node>:<service>" entries that is_remote_running reports down.
STOPPED=""
is_remote_running() { case " $STOPPED " in *" $1:$2 "*) return 1 ;; esac; return 0; }
RESTARTED="" RAN=""
remote_systemd_restart() { RESTARTED+="$1:$2 "; }
remote_run() { RAN+="$1:${*:2} "; }
cubectl() { echo "$CUBE_NODE_CONTROL_JSON"; }
_health_fail_log() { SEEN_CODE=$ERR_CODE; SEEN_LOG=$ERR_LOG; SEEN_MSG=$ERR_MSG; }

pass=0 fail=0
ck() { [ "$1" = "$2" ] && pass=$((pass+1)) || { fail=$((fail+1)); echo "FAIL: $3 -> got '$1' want '$2'"; }; }

controls() { # controls <host>=<mgmt ip>...: sets the hostnames, the node JSON and every named to "ok"
    local h j="" n=""
    rm -f "$T"/rndc.* "$T"/named.* "$T"/tuning.* "$T"/ssh.*
    CUBE_NODE_CONTROL_HOSTNAMES=()
    for h in "$@" ; do
        CUBE_NODE_CONTROL_HOSTNAMES+=("${h%%=*}")
        j+="${j:+,}{\"hostname\":\"${h%%=*}\",\"role\":\"control-converged\",\"ip\":{\"management\":\"${h#*=}\"}}"
        n+="${h%%=*} api up\n${h%%=*} central up\n${h%%=*} worker up\n${h%%=*} producer up\n${h%%=*} mdns up\n"
        echo ok > "$T/rndc.${h#*=}"
    done
    CUBE_NODE_CONTROL_JSON="[$j]"
    SVC_LIST="$n"
}
named_rndc() { echo "$2" > "$T/rndc.$1"; }   # named_rndc <mgmt ip> ok|reset|hang

check() { # check <stopped entries...>: runs the check, then the repair it gates
    STOPPED="$*" ERR_CODE=0 ERR_LOG="" ERR_MSG="" SEEN_CODE="" SEEN_LOG="" SEEN_MSG="" RESTARTED="" RAN=""
    rm -f "$T/rndc.log" "$T/dig.log" "$T/ssh.log" "$T/timeout.log"
    touch "$T/dig.log" "$T/ssh.log" "$T/timeout.log"
    health_designate_check
    [ "$SEEN_CODE" = "0" ] || _health_designate_auto_repair
}
msg_has() { echo -e "$SEEN_MSG" | grep -cF -- "$1"; }

# ---- 1cc ----
controls cc1=10.1.0.1

# 1. healthy: rndc goes to the management address with designate's key, nothing restarts
check
ck "$SEEN_CODE" 0 "1cc healthy: ERR_CODE"
ck "$(cat "$T/rndc.log")" "-k /etc/designate/rndc.key -s 10.1.0.1 status" "1cc healthy: rndc to the mgmt address, designate's key"
ck "$RESTARTED" "" "1cc healthy: no restart"

# 2. named running but refusing rndc (#2271)
named_rndc 10.1.0.1 reset
check
ck "$SEEN_CODE" 14 "1cc rndc reset: ERR_CODE 14"
ck "$SEEN_LOG" "journalctl -n 200 -u named" "1cc rndc reset: ERR_LOG is named's journal"
ck "$(msg_has 'cc1 named refuses rndc: rndc: recv failed: connection reset')" 1 "1cc rndc reset: ERR_MSG names the node and rndc's error"
ck "$RAN" "cc1:timeout 1 /usr/local/bin/cubectl node rsync -r control /etc/designate/rndc.key " "1cc rndc reset: repair re-syncs the key"
ck "$RESTARTED" "cc1:named " "1cc rndc reset: repair restarts named"

# 2b. a key mismatch: rndc explains over several lines, the detail keeps the first
named_rndc 10.1.0.1 badkey
check
ck "$SEEN_CODE" 14 "1cc bad key: ERR_CODE 14"
ck "$(msg_has 'cc1 named refuses rndc: rndc: connection to remote host closed.')" 1 "1cc bad key: ERR_MSG keeps rndc's first line"
ck "$(msg_has 'key is invalid')" 0 "1cc bad key: and not the explanation"
ck "$RESTARTED" "cc1:named " "1cc bad key: repair restarts named"

# 3. rndc gets no answer: bounded by SRVSTO
named_rndc 10.1.0.1 hang
s=$(date +%s)
check
ck "$SEEN_CODE" 14 "1cc rndc hang: ERR_CODE 14"
ck "$(msg_has 'cc1 named refuses rndc: no answer in 1s')" 1 "1cc rndc hang: ERR_MSG says it timed out"
ck "$(( $(date +%s) - s <= 4 ))" 1 "1cc rndc hang: check and repair probes each end at SRVSTO"

# 4. named stopped: still code 8, and rndc is not asked
named_rndc 10.1.0.1 ok
check cc1:named
ck "$SEEN_CODE" 8 "1cc named stopped: ERR_CODE 8"
ck "$(msg_has 'refuses rndc')" 0 "1cc named stopped: no rndc message"
ck "$RESTARTED" "cc1:named " "1cc named stopped: repair restarts named once"

# 5. a designate service down outranks named, as before
check cc1:designate-worker
ck "$SEEN_CODE" 5 "1cc worker stopped: ERR_CODE 5"

# ---- 3cc ----
controls cc1=10.0.0.1 cc2=10.0.0.2 cc3=10.0.0.3

# 6. healthy: every control's named is asked once
check
ck "$SEEN_CODE" 0 "3cc healthy: ERR_CODE"
ck "$(cut -d' ' -f4 "$T/rndc.log" | paste -sd' ')" "10.0.0.1 10.0.0.2 10.0.0.3" "3cc healthy: one rndc per control"

# 7. only cc2's named refuses rndc: named and restarted there only
named_rndc 10.0.0.2 reset
check
ck "$SEEN_CODE" 14 "3cc cc2 rndc reset: ERR_CODE 14"
ck "$(msg_has 'refuses rndc')" 1 "3cc cc2 rndc reset: one rndc message"
ck "$(msg_has 'cc2 named refuses rndc')" 1 "3cc cc2 rndc reset: the message names cc2"
ck "$RESTARTED" "cc2:named " "3cc cc2 rndc reset: repair restarts cc2's named only"

# 8. a hostname missing from the node list: falls back to the name itself
CUBE_NODE_CONTROL_JSON="[]"
out=$(_health_named_rndc cc9); rc=$?
ck "$rc" 1 "unknown host: probe fails"
ck "$(tail -1 "$T/rndc.log" | cut -d' ' -f4)" "cc9" "unknown host: rndc is pointed at the name"

# ---- #2394: named runs and answers rndc, but forwards to other servers than net.dns ----
# named.conf's options block as config_designate renders it, copied from a 1cc
# (CUBE_3.3.0_20261201-1621, net.dns.primary=8.8.8.8; execution-log-1cc.md, 2026-12-07),
# with the forwarders block replaced by the given lines. The commented block above it is the template's.
named_conf() { # named_conf <node> <forwarders block line>...
    local h=$1 l
    shift
    { cat <<'EOF'
options {
        directory "/var/named";

        // If your ISP provided one or more IP addresses for stable
        // nameservers, you probably want to use them as forwarders.
        // Uncomment the following block, and insert the addresses replacing
        // the all-0's placeholder.

        // forwarders {
        //      0.0.0.0;
        // };

        dnssec-validation auto;

        auth-nxdomain no;    # conform to RFC1035
        listen-on-v6 { ::1; };

        allow-new-zones yes;
        request-ixfr no;
        listen-on port 53 { any; };
        allow-query { any; };
        allow-transfer { none; };

        recursion yes;
EOF
      for l in "$@" ; do printf '        %s\n' "$l" ; done
      printf '        forward only;\n};\n' ; } > "$T/named.$h"
}
fwd() { local h=$1 a ; shift ; local b=("forwarders {") ; for a in "$@" ; do b+=("        $a;") ; done ; b+=("" "" "};") ; named_conf $h "${b[@]}" ; }
net_dns() { # net_dns <node> [primary [secondary [tertiary]]]: what hex_tuning sets from settings.txt
    local h=$1 k v=() ; shift
    : > "$T/tuning.$h"
    for k in primary secondary tertiary ; do
        [ $# -gt 0 ] || break
        echo "T_net_dns_$k=\"$1\"" >> "$T/tuning.$h" ; shift
    done
}
looked_up() { wc -l < "$T/dig.log" | tr -d ' '; }

controls cc1=10.1.0.1

# 9. healthy: named forwards to net.dns -> ok, asked once over ssh, bounded, nothing looked up
fwd cc1 8.8.8.8 ; net_dns cc1 8.8.8.8
check
ck "$SEEN_CODE" 0 "fwd = net.dns: ERR_CODE"
ck "$(grep -c "root@cc1 hex_sdk health_named_forwarders$" "$T/ssh.log")" 1 "fwd = net.dns: asked cc1 once"
ck "$(grep -c "^timeout 11 ssh$" "$T/timeout.log")" 1 "fwd = net.dns: ssh bounded at SRVSTO (1) + 10"
ck "$(grep -c 'ssh -n root@cc1' "$T/ssh.log")" 1 "fwd = net.dns: ssh -n keeps stdin"
ck "$(looked_up)" 0 "fwd = net.dns: no lookup"

# 10. the #2394 case: forwarders edited to an unreachable address -> 15, naming the node and both lists
fwd cc1 192.0.2.1
check
ck "$SEEN_CODE" 15 "fwd edited: ERR_CODE 15"
ck "$(msg_has 'cc1 named forwarders differ from net.dns: named forwards to 192.0.2.1, net.dns is 8.8.8.8')" 1 "fwd edited: ERR_MSG names the node, both lists"
ck "$SEEN_LOG" "journalctl -n 200 -u named" "fwd edited: ERR_LOG is named's journal"
ck "$RESTARTED$RAN" "" "fwd edited: repair restarts nothing"
ck "$(looked_up)" 0 "fwd edited: no lookup"

# 11. three servers, in another order: the same set is ok; one changed is not
fwd cc1 10.2.0.3 10.2.0.1 10.2.0.2 ; net_dns cc1 10.2.0.1 10.2.0.2 10.2.0.3
check
ck "$SEEN_CODE" 0 "three, reordered: ERR_CODE"
fwd cc1 10.2.0.1 10.2.0.2
check
ck "$SEEN_CODE" 15 "one dropped: ERR_CODE 15"
ck "$(msg_has 'named forwards to 10.2.0.1 10.2.0.2, net.dns is 10.2.0.1 10.2.0.2 10.2.0.3')" 1 "one dropped: ERR_MSG lists both"

# 12. no net.dns: the template renders an empty block -> ok; forwarders added by hand -> 15
fwd cc1 ; net_dns cc1
check
ck "$SEEN_CODE" 0 "no net.dns: ERR_CODE"
named_conf cc1 'forwarders { 192.0.2.1; };'
check
ck "$SEEN_CODE" 15 "no net.dns, one-line forwarders: ERR_CODE 15"
ck "$(msg_has 'named forwards to 192.0.2.1, net.dns is none')" 1 "no net.dns, one-line forwarders: ERR_MSG says none"
named_conf cc1
net_dns cc1 8.8.8.8
check
ck "$(msg_has 'named forwards to none, net.dns is 8.8.8.8')" 1 "forwarders block removed: ERR_MSG says none"

# 13. the template's commented block is not read as forwarders
fwd cc1 8.8.8.8
check
ck "$SEEN_CODE" 0 "commented 0.0.0.0 ignored: ERR_CODE"

# 14. it cannot run (ssh fails, or the node's hex_sdk lacks it): not a fault
fwd cc1 192.0.2.1
echo down > "$T/ssh.cc1"
check
ck "$SEEN_CODE" 0 "ssh down: ERR_CODE"
echo old > "$T/ssh.cc1"
check
ck "$SEEN_CODE" 0 "hex_sdk without it: ERR_CODE"
rm -f "$T/ssh.cc1"

# 15. rndc refused still wins, and the forwarders are not read
named_rndc 10.1.0.1 reset
check
ck "$SEEN_CODE" 14 "rndc refused: ERR_CODE 14"
ck "$(wc -l < "$T/ssh.log" | tr -d ' ')" 0 "rndc refused: forwarders not read"

# 16. 3cc: only cc2's forwarders were edited
controls cc1=10.0.0.1 cc2=10.0.0.2 cc3=10.0.0.3
for h in cc1 cc3 ; do fwd $h 8.8.8.8 ; net_dns $h 8.8.8.8 ; done
fwd cc2 192.0.2.1 ; net_dns cc2 8.8.8.8
check
ck "$SEEN_CODE" 15 "3cc cc2 edited: ERR_CODE 15"
ck "$(msg_has 'named forwarders differ from net.dns')" 1 "3cc cc2 edited: one message"
ck "$(msg_has 'cc2 named forwarders differ from net.dns')" 1 "3cc cc2 edited: the message names cc2"
ck "$(grep -c 'hex_sdk health_named_forwarders$' "$T/ssh.log")" 3 "3cc: every control asked"

# ---- 19. the error code has a description ----
ck "$(PROG=test; . "$DIR/../modules/errcodes"; echo "${ERR_CODE[designate,14]}")" "named refuses rndc" "errcodes: designate 14"
ck "$(PROG=test; . "$DIR/../modules/errcodes"; echo "${ERR_CODE[designate,15]}")" "named forwarders differ from net.dns" "errcodes: designate 15"

# ---- 20. negative control: the check before the fix passes a named that refuses rndc ----
BASE_SRC=$T/base.sh
BASE_REF=437a9055
if git -C "$DIR" show "$BASE_REF:core/sdk_sh/modules/sdk_health.sh" > "$BASE_SRC" 2>/dev/null; then
    load "$BASE_SRC" health_designate_check _health_designate_auto_repair
    controls cc1=10.1.0.1
    named_rndc 10.1.0.1 reset
    check
    ck "$SEEN_CODE" 0 "negative control: unfixed check passes a named that refuses rndc"
    ck "$RESTARTED" "" "negative control: unfixed repair restarts nothing"
else
    echo "SKIP: negative control needs git object $BASE_REF"
fi

# ---- 21. negative control: develop before #2394 passes a named whose forwarders were edited ----
BASE_REF=ac8c4aa5
if git -C "$DIR" show "$BASE_REF:core/sdk_sh/modules/sdk_health.sh" > "$BASE_SRC" 2>/dev/null; then
    load "$BASE_SRC" _health_named_rndc health_designate_check
    controls cc1=10.1.0.1
    fwd cc1 192.0.2.1 ; net_dns cc1 8.8.8.8
    check
    ck "$SEEN_CODE" 0 "negative control: develop's check passes a named whose forwarders were edited"
else
    echo "SKIP: negative control needs git object $BASE_REF"
fi

echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
