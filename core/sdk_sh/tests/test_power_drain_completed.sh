#!/bin/bash
#
# Unit test for the wait loop of power_drain_host in ../modules/sdk_power.sh
# (#1440): a migration nova closed as "completed" while instances.host still
# names the source gets a verdict -- the record is corrected only when the domain
# provably runs on the destination and not on the source, else the VM is reported
# with the reason -- and the wait for any one VM is bounded. Also: vms_done while
# a VM still migrates, and the drain_timing history across attempts.
# Fakes nova's tables, virsh, neutron and the clock (sleep advances it).
#   Run: bash test_power_drain_completed.sh   (exit 0 = pass)
#
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC=${SRC:-$DIR/../modules/sdk_power.sh}
for fn in power_drain_host _power_drain_vm_bound _power_drain_closed_settle _power_drain_unbind_source \
          _power_roll_drain_poll _power_roll_write ; do
    body="$(awk -v f="^${fn}\\\\(\\\\)" '$0~f{p=1} p{print} p&&/^}/{exit}' "$SRC")"
    [ -n "$body" ] || echo "note: $fn not in $SRC"
    eval "$body"
done
eval "$(grep '^_power_roll_set_node_num()' "$SRC")"

T=$(mktemp -d); trap 'rm -rf $T' EXIT
ROLLING_DIR=$T/rolling; mkdir -p $ROLLING_DIR; ROLLING_JOB=$ROLLING_DIR/job.json
CLUSTER_ACTIVE_RUNNING=$ROLLING_DIR/active_running; HOSTNAME=c1
CALLS=$T/calls; TLOG=$ROLLING_DIR/drain_timing.p4.log
pass=0 fail=0
chk(){ if [ "$2" = "$3" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $1: got [$2] want [$3]"; fi; }
has(){ grep -qF -- "$1" ${2:-$CALLS} && echo y || echo n; }

# --- clock ---
date(){ [ "$*" = +%s ] && cat $T/clock || command date "$@"; }
LIMIT=10000 ROLLING_DRAIN_POLL=10
sleep(){ local t=$(( $(cat $T/clock) + ${1%.*} )); echo $t > $T/clock; tick
         [ $t -lt $LIMIT ] || { echo HUNG > $T/hung; exit 9; }; }
tick(){ :; }

# --- stubs ---
log_info(){ :; }; log_warning(){ echo "warn $*" >> $CALLS; }; log_error(){ echo "err $*" >> $CALLS; }
Quiet(){ :; }; HEX_SDK=sdk; sdk(){ [ "$1" != _os_nova_service_user ] || echo "svc-$2"; }; /usr/sbin/hex_log_event(){ echo "event $*" >> $CALLS; }
cubectl(){ echo '[{"hostname":"p4"},{"hostname":"p5"}]'; }
_power_nonmigratable_vms(){ :; }; _power_roll_kind(){ echo restart; }; _power_roll_aborted(){ return 1; }
nova(){ echo "nova $*" >> $CALLS; echo running > $T/mstatus; echo 30 > $T/mid; }
remote_run(){ [ -e $T/unreach.$1 ] && return 255; cat $T/dom.$1 2>/dev/null; return 0; }
OPENSTACK=osc
osc(){ case "$*" in
    # like nova, ACTIVE also returns a VM that is MIGRATING
    "server list"*"--status ACTIVE"*) [ "$(cat $T/host)" != p4 ] || echo v1 ;;
    "server list"*"--status MIGRATING"*) [ -e $T/isactive ] || [ "$(cat $T/host)" != p4 ] || echo v1 ;;
    "server list"*"-c Status") cat $T/states ;;
    "endpoint list"*) echo http://vip:9696/ ;;
    "token issue"*) echo "tok:${OS_USERNAME:-admin}:${OS_PASSWORD:-}" ;;
    "port list --device-id v1"*) echo port1 ;; esac; }
curl(){ case "$*" in
    # neutron: only the service role may delete a binding
    *"-X DELETE"*) case "$*" in *"X-Auth-Token: tok:svc-username:svc-password"*) ;; *) printf 403 ; return ;; esac
        echo "curl DELETE ${*: -1}" >> $CALLS; printf 204 ;;
    *) printf '{"bindings":[{"host":"p4","status":"INACTIVE"},{"host":"p5","status":"%s"}]}' $DSTBIND ;; esac; }
MYSQL=sql
sql(){ case "$*" in
    *"UPDATE instances"*) echo "update ${*: -1}" >> $CALLS; [ "$(cat $T/host)" = p4 ] && { echo p5 > $T/host; echo 1; } || echo 0 ;;
    *"SELECT host FROM instances"*) cat $T/host ;;
    *"MAX(id)"*) echo ${OLDID:-NULL} ;;
    *"SELECT status FROM migrations"*) # honour "id > N"
        local min=$(echo "$*" | sed -n 's/.*id > \([0-9]*\).*/\1/p')
        [ "$(cat $T/mid)" -gt "${min:-0}" ] && cat $T/mstatus ;;
    *"SELECT dest_compute"*) echo p5 ;;
    *"memory_mb"*) echo ${MEM:-16384} ;;
    *migration_context*) echo ${CTX:-0} ;;
    *"FROM compute_nodes"*) printf '7\tp5\n' ;; esac; }

# newvm: v1 runs on p4; nova's record says so too
newvm(){ echo 1000 > $T/clock; echo p4 > $T/host; echo v1 > $T/dom.p4; : > $T/dom.p5; : > $CALLS
         touch $T/isactive; echo "" > $T/mstatus; echo 0 > $T/mid; rm -f $T/hung $T/unreach.* $ROLLING_DIR/.stuck.*
         DSTBIND=ACTIVE CTX=0 OLDID=NULL MEM=16384; tick(){ :; }; }
moved(){ : > $T/dom.p4; echo v1 > $T/dom.p5; }
drain(){ ( power_drain_host p4 ) >/dev/null 2>&1; RC=$?; [ -e $T/hung ] && RC=hung; TOOK=$(( $(cat $T/clock) - 1000 )); }
stuck(){ cat $ROLLING_DIR/.stuck.p4 2>/dev/null; }

# 1. completed, record on the source, domain on the destination -> corrected
newvm; tick(){ [ $(cat $T/clock) -ge 1020 ] && { moved; echo completed > $T/mstatus; }; }
drain
chk "1 drained" "$RC" 0
chk "1 after the grace, in minutes" "$([ $TOOK -ge 60 ] && [ $TOOK -le 180 ] && echo y)" y
chk "1 one atomic update" "$(grep -c "^update UPDATE instances SET host='p5', node='p5', compute_id=7, task_state=NULL" $CALLS)" 1
chk "1 guarded by the old record" "$(has "WHERE uuid='v1' AND host='p4' AND task_state='migrating'")" y
chk "1 logged" "$(has 'warn rolling drain: nova closed the migration of v1')" y
chk "1 timing" "$(grep -cE '^[0-9]+ done v1 -> p5 \([0-9]+s, nova record corrected\)' $TLOG)" 1
chk "1 stale source binding removed" "$(grep '^curl' $CALLS)" "curl DELETE http://vip:9696/v2.0/ports/port1/bindings/p4"

# 2. nova finalises within the grace -> untouched
newvm; tick(){ local t=$(cat $T/clock); [ $t -ge 1020 ] && { moved; echo completed > $T/mstatus; }; [ $t -ge 1040 ] && echo p5 > $T/host; }
drain; chk "2 drained" "$RC" 0; chk "2 no update" "$(has update)" n; chk "2 no delete" "$(has DELETE)" n

# 3. the destination does not hold the active binding -> bindings left alone
newvm; DSTBIND=INACTIVE; tick(){ moved; echo completed > $T/mstatus; }
drain; chk "3 drained" "$RC" 0; chk "3 no delete" "$(has DELETE)" n; chk "3 warned" "$(has 'no active binding on p5')" y

# 4. never correct what is not proven: domain still on the source, nowhere, in both, or a context to apply
newvm; tick(){ echo completed > $T/mstatus; }
drain; chk "4a stuck" "$RC" 1; chk "4a no update" "$(has update)" n
chk "4a reason" "$(stuck)" "v1 (migration completed but its domain is still on p4)"
newvm; tick(){ : > $T/dom.p4; echo completed > $T/mstatus; }
drain; chk "4b stuck" "$RC" 1; chk "4b no update" "$(has update)" n
chk "4b reason" "$(stuck)" "v1 (migration completed but its domain does not run on p5)"
newvm; tick(){ echo v1 > $T/dom.p5; echo completed > $T/mstatus; }
drain; chk "4c both: stuck" "$RC" 1; chk "4c no update" "$(has update)" n
newvm; CTX=1; tick(){ moved; echo completed > $T/mstatus; }
drain; chk "4d context: stuck" "$RC" 1; chk "4d no update" "$(has update)" n
newvm; touch $T/unreach.p5; tick(){ moved; echo completed > $T/mstatus; }
drain; chk "4e destination unreachable: stuck" "$RC" 1; chk "4e no update" "$(has update)" n
chk "4e reason" "$(stuck)" "v1 (migration completed but the domains on p5 cannot be listed)"
chk "4e bounded" "$([ $TOOK -le 400 ] && echo y)" y

# 5. an older completed row (the VM's inbound migration) is not this one's outcome
newvm; OLDID=29; echo 29 > $T/mid; echo completed > $T/mstatus
nova(){ :; }   # accepted, the new row comes later
tick(){ local t=$(cat $T/clock); [ $t -ge 1200 ] && { echo 30 > $T/mid; echo running > $T/mstatus; }; [ $t -ge 1300 ] && echo p5 > $T/host; }
drain; chk "5 waits for the new row" "$RC" 0; chk "5 no update" "$(has update)" n
nova(){ echo "nova $*" >> $CALLS; echo running > $T/mstatus; echo 30 > $T/mid; }

# 6. any other endless state is bounded, scaled for a large VM
newvm; drain
chk "6 stuck, not hung" "$RC" 1
chk "6 default bound" "$([ $TOOK -ge 1800 ] && [ $TOOK -le 1900 ] && echo y)" y
chk "6 reason" "$(stuck)" "v1 (no verdict in 1800s, nova: running)"
newvm; MEM=262144; drain; chk "6 256 GiB bound" "$([ $TOOK -ge 7680 ] && [ $TOOK -le 7800 ] && echo y)" y

# 7. retry: the VM is MIGRATING now; the drain must not pass over it
newvm; rm -f $T/isactive; echo 30 > $T/mid; echo running > $T/mstatus
drain; chk "7 still waits for it" "$RC" 1
chk "7 no second request" "$(has 'nova live-migration')" n
newvm; rm -f $T/isactive; echo 30 > $T/mid; moved; echo completed > $T/mstatus
drain; chk "7 settles it" "$RC" 0

# 8. the timing log keeps every attempt
rm -f $TLOG; newvm; drain; newvm; tick(){ echo p5 > $T/host; }; drain
chk "8 attempts" "$(grep -c ' attempt p4 ' $TLOG)" 2
chk "8 starts have an outcome" "$(grep -c ' start v1' $TLOG)/$(grep -cE ' (done|error) v1' $TLOG)" 2/2

# 9. vms_done: a VM still migrating is not done
echo '{"nodes":[{"hostname":"p4"}]}' > $ROLLING_JOB
poll(){ : > $T/sentinel; ( sleep(){ [ -e $T/polled ] && rm -f $T/sentinel $T/polled || touch $T/polled; }; rm -f $T/polled; _power_roll_drain_poll p4 $1 $T/sentinel $2 ); jq -c '.nodes[0]|[.vms_done,.vms_paused]' $ROLLING_JOB; }
printf 'MIGRATING\n' > $T/states; chk "9 last one migrating" "$(poll 6 6)" "[5,0]"
printf 'MIGRATING\nSUSPENDED\nSHUTOFF\nACTIVE\n' > $T/states; chk "9 mixed" "$(poll 6 7)" "[4,1]"
: > $T/states; chk "9 all gone" "$(poll 6 6)" "[6,0]"

echo "PASS=$pass FAIL=$fail"
[ $fail -eq 0 ]
