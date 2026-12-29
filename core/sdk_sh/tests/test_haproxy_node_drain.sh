#!/bin/bash
#
# Unit test for haproxy_node_drain / _reapply / _undrain in ../modules/sdk_haproxy.sh
# (#1390). A fake admin socket keeps one line per server and answers "show servers
# state", "show stat" and "set server ... state" in haproxy 2.8's format; it logs
# every state change.
#   Run: bash test_haproxy_node_drain.sh   (exit 0 = pass)
#
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
T=$(mktemp -d); trap 'rm -rf $T' EXIT
PROG=test HAPROXY_DRAIN_DIR=$T/drain ROLLING_LB_DRAIN_SECS=1 ROLLING_LB_CHECK_SECS=0
source "$DIR/../modules/sdk_haproxy.sh"
UNIT=$DIR/../../haproxy/haproxy-ha.service
log_info(){ :; }; log_warning(){ echo "warn $*" >> $T/log; }
pass=0 fail=0
chk(){ if [ "$2" = "$3" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $1: got [$2] want [$3]"; fi; }

# DB: be srv addr op adm backup sessions port agentport
DB=$T/db
fresh(){ cat > $DB <<EOT
nova_placement c1 10.0.0.1 2 0 0 ${SESS:-0} 8778 0
nova_placement c2 10.0.0.2 2 0 0 0 8778 0
nova_placement c3 10.0.0.3 2 0 0 0 8778 0
galera c1 10.0.0.1 2 0 0 5 3306 13306
galera c2 10.0.0.2 2 0 1 0 3306 13306
galera c3 10.0.0.3 2 0 1 0 3306 13306
ceph_dashboard c1 10.0.0.1 2 0 0 0 7442 0
ceph_dashboard c2 10.0.0.2 0 0 0 0 7442 0
one_server c1 10.0.0.1 2 0 0 0 9999 0
EOT
: > $T/sets; }
_haproxy_socks(){ echo admin.sock; }
_haproxy_ctl(){
    local cmd k st adm
    while IFS= read -r cmd ; do
        case "$cmd" in
            *"show servers state"*) printf '1\n# be_id be_name srv_id srv_name\n'
                awk '{print 1,$1,1,$2,$3,$4,$5,1,1,9,6,3,6,6,0,0,0,"-",$8,"-",0,0,"-","-",$9}' $DB ;;
            *"show stat"*) echo "# pxname,svname"
                awk '{printf "%s,%s,0,0,%s,0,,1,0,0,,0,,0,0,0,0,UP,1,%s,%s,0,\n",$1,$2,$7,1-$6,$6}' $DB ;;
            *"set server"*) read -r _ _ k _ st <<< "$cmd"
                case $st in ready) adm=0 ;; drain) adm=8 ;; maint) adm=1 ;; esac
                echo "$k $st" >> $T/sets
                awk -v k=$k -v a=$adm '$1"/"$2 == k {$5=a} {print}' $DB > $DB.n && mv $DB.n $DB ;;
        esac
    done <<< "${2//;/$'\n'}"
}
_haproxy_server_answers(){ echo "$*" >> $T/probes; [ "${ANSWERS:-1}" = 1 ]; }
adm(){ awk -v b=$1 -v s=$2 '$1==b && $2==s {print $5}' $DB; }
sets(){ grep "^$1/" $T/sets | cut -d' ' -f2 | tr '\n' ' '; }

# 1. drain: new connections away first, then maint; a primary straight to maint
fresh; haproxy_node_drain c1 10.0.0.1
chk "1 placement" "$(sets nova_placement)" "drain maint "
chk "1 galera primary" "$(sets galera)" "maint "
chk "1 no other usable server" "$(sets ceph_dashboard)$(sets one_server)" ""
chk "1 peers untouched" "$(adm nova_placement c2)$(adm galera c2)" 00
chk "1 noted" "$(cat $HAPROXY_DRAIN_DIR/node)" "c1 10.0.0.1"

# 2. haproxy starts again and has forgotten it -> repeated; second pass is a no-op
fresh; haproxy_node_reapply
chk "2 out again" "$(sets nova_placement)$(sets galera)" "maint maint "
: > $T/sets; haproxy_node_reapply; chk "2 idempotent" "$(cat $T/sets)" ""
# the peers fail meanwhile: the backend gets its last server back
sed -i 's/^\(nova_placement c[23] [^ ]*\) 2/\1 0/' $DB; haproxy_node_reapply
chk "2 last server released" "$(sets nova_placement)" "ready "
sed -i 's/^\(nova_placement c[23] [^ ]*\) 0/\1 2/' $DB; haproxy_node_reapply

# 3. undrain: checked before it gets traffic; a primary that answers in one step
: > $T/sets; : > $T/probes; haproxy_node_undrain; rc=$?
chk "3 rc" "$rc" 0
chk "3 placement" "$(sets nova_placement)" "drain ready "
chk "3 galera" "$(sets galera)" "ready "; chk "3 galera probed" "$(cat $T/probes)" "10.0.0.1 3306 13306"
chk "3 all in" "$(awk '$5 != 0' $DB)" ""; chk "3 note gone" "$([ -e $HAPROXY_DRAIN_DIR ] && echo y)" ""
haproxy_node_undrain; chk "3 again: no-op" "$?" 0
haproxy_node_reapply; chk "3 nothing to repeat" "$(awk '$5 != 0' $DB)" ""

# 4. a primary that does not answer must not be taken for UP
fresh; haproxy_node_drain c1 10.0.0.1; : > $T/sets; ANSWERS=0 haproxy_node_undrain
chk "4 via the checks" "$(sets galera)" "drain ready "

# 5. an operator's own maint stays
fresh; sed -i 's/^\(nova_placement c1 [^ ]* 2\) 0/\1 1/' $DB
haproxy_node_drain c1 10.0.0.1; haproxy_node_undrain
chk "5 operator maint kept" "$(adm nova_placement c1)" 1; chk "5 ours back" "$(adm galera c1)" 0

# 6. the next node's drain first gives back a leftover
fresh; haproxy_node_drain c1 10.0.0.1; haproxy_node_drain c2 10.0.0.2
chk "6 c1 back, c2 out" "$(adm nova_placement c1)$(adm nova_placement c2)" 01

# 7. a stale note does not take a healthy node out
fresh; touch -d '3 hours ago' $HAPROXY_DRAIN_DIR/node; haproxy_node_reapply
chk "7 stale note" "$(cat $T/sets)" ""; rm -rf $HAPROXY_DRAIN_DIR

# 8. open connections: bounded wait, then cut
SESS=3 fresh; s=$SECONDS; haproxy_node_drain c1 10.0.0.1
chk "8 bounded" "$([ $((SECONDS - s)) -le 4 ] && echo y)" y; chk "8 cut" "$(adm nova_placement c1)" 1

# 9. haproxy-ha repeats the drain when it starts on a new VIP holder
chk "9 unit" "$(grep -c '^ExecStartPost=-.*/run/cube_haproxy_drain.*haproxy_node_reapply' $UNIT)" 1
chk "no warnings" "$(cat $T/log 2>/dev/null)" ""

echo "PASS=$pass FAIL=$fail"
[ $fail -eq 0 ]
