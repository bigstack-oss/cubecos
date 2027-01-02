#!/bin/bash
#
# mon_osd_down_out_interval has one home, the central config (#2639): ceph.conf
# does not carry it, cluster start seeds the usual 20 without touching a running
# roll's 3600, every mon runs 3600 during a roll (also one started with an older
# ceph.conf) and 20 after it. A fake ceph resolves the value as a mon does:
# default < central < ceph.conf < runtime override.
#   Run: bash test_ceph_down_out_interval.sh   (exit 0 = pass)
#
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC=${SRC:-$DIR/../modules/sdk_ceph.sh}
PWR=${PWR:-$DIR/../modules/sdk_power.sh}
CONF_CPP=${CONF_CPP:-$DIR/../../modules/config_ceph.cpp}
PROJ_FN=${PROJ_FN:-$DIR/../../main/proj_functions}
extract(){ awk -v f="^${2}\\\\(\\\\)" '$0~f{p=1} p{print} p&&/}[[:space:]]*$/&&(/^}/||/\(\) *{/){exit}' "$1"; }
eval "$(grep '^CEPH_DOWN_OUT_' "$SRC")"
for fn in _ceph_down_out_central _ceph_quorum_mons _ceph_down_out_effective _ceph_down_out_roll_held \
          ceph_down_out_interval_sync _ceph_down_out_roll_verify ceph_enter_rolling ceph_leave_rolling ; do
    eval "$(extract "$SRC" $fn)"
done
eval "$(extract "$PWR" power_roll_watchdog)"

T=$(mktemp -d); trap 'rm -rf $T' EXIT
pass=0 fail=0
chk(){ if [ "$2" = "$3" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $1: got [$2] want [$3]"; fi; }

# --- stubs ---
LOG=$T/log; : > $LOG
log_info(){ echo "info $*" >> $LOG; }; log_warning(){ echo "warn $*" >> $LOG; }
Quiet(){ local n=0; [ "$1" = -n ] && { n=1; shift; }; eval $* >/dev/null 2>&1 || [ $n = 1 ]; }
sleep(){ :; }; cluster_rolling_marker_set(){ :; }; cluster_rolling_marker_clear(){ :; }
MONS="m1 m2 m3"; UP=1; TELL_OK=1
CEPH=ceph
eff(){ cat $T/run.$1 2>/dev/null || cat $T/file.$1 2>/dev/null || cat $T/central 2>/dev/null || echo 600; }
ceph(){
    [ $UP = 1 ] || return 1
    case "$*" in
        "config dump -f json")
            printf '[{"section":"osd","name":"osd_beacon_report_interval","value":"5"}'
            [ -e $T/central ] && printf ',{"section":"global","name":"mon_osd_down_out_interval","value":"%s"}' "$(cat $T/central)"
            echo ']' ;;
        "config dump") [ -e $T/central ] && echo "global  advanced  mon_osd_down_out_interval  $(cat $T/central)" ;;
        "config set global mon_osd_down_out_interval "*) echo $5 > $T/central ;;
        "config rm global mon_osd_down_out_interval") rm -f $T/central ;;
        "quorum_status -f json") echo "$MONS" | jq -R '{quorum_names: split(" ")}' ;;
        "tell mon."*" config get mon_osd_down_out_interval") jq -n --arg v "$(eff ${2#mon.})" '{mon_osd_down_out_interval:$v}' ;;
        "tell mon."*" config set mon_osd_down_out_interval "*) [ $TELL_OK = 1 ] && echo $6 > $T/run.${2#mon.} ;;
        "tell mon."*" config unset mon_osd_down_out_interval") rm -f $T/run.${2#mon.} ;;
        *) echo "unexpected: ceph $*" >> $LOG ; return 1 ;;
    esac
}
mkdir $T/bin; printf '#!/bin/sh\n[ -e %s/cephfs ]\n' $T > $T/bin/mountpoint; chmod +x $T/bin/mountpoint; PATH=$T/bin:$PATH
ROLLING_JOB=$T/job.json; ROLLING_RECOVER_MARKER=$T/recover
job(){ echo "{\"state\":\"$1\"}" > $ROLLING_JOB; }
all(){ local m o=""; for m in $MONS; do o="$o $(eff $m)"; done; echo $o; }
central(){ cat $T/central 2>/dev/null || echo unset; }
reset(){ rm -f $T/central $T/run.* $T/file.* $T/job.json $T/recover; touch $T/cephfs; : > $LOG; UP=1; TELL_OK=1; }

# 1. ceph.conf no longer carries the value; cluster start seeds the central config,
# not the commit, which has no mon quorum on the first control node of a cold boot
chk "1 no ceph.conf line" "$(grep -c 'mon osd down out interval' "$CONF_CPP")" 0
chk "1 start seeds"       "$(extract "$PROJ_FN" cube_cluster_start_cluster | grep -c ceph_down_out_interval_sync)" 1
chk "1 commit does not"   "$(grep -c ceph_down_out_interval_sync "$CONF_CPP")" 0

# 2. fresh install / upgraded cluster without the key -> 20, not ceph's 600
reset; ceph_down_out_interval_sync; chk "2 seeded" "$(all)" "20 20 20"

# 3. a cluster start during a roll keeps 3600: job running, cephfs away, local marker
reset; echo 3600 > $T/central; job running; ceph_down_out_interval_sync; chk "3 job running" "$(central)" 3600
rm -f $T/cephfs; ceph_down_out_interval_sync; chk "3 cephfs not mounted" "$(central)" 3600
touch $T/cephfs $T/recover; job done; ceph_down_out_interval_sync; chk "3 local marker" "$(central)" 3600

# 4. a leftover 3600 goes once no roll holds it; an operator's value and a dead mon are left alone
rm -f $T/recover; ceph_down_out_interval_sync; chk "4 leftover, job done" "$(central)" 20
echo 3600 > $T/central; rm -f $ROLLING_JOB; ceph_down_out_interval_sync; chk "4 leftover, no job" "$(central)" 20
echo 900 > $T/central; ceph_down_out_interval_sync; chk "4 operator value" "$(central)" 900
reset; UP=0; ceph_down_out_interval_sync; chk "4 mons down rc" "$?" 1; UP=1; chk "4 mons down, not seeded" "$(central)" unset

# 5. roll with every mon on the new ceph.conf
reset; echo 20 > $T/central; ceph_enter_rolling
chk "5 roll" "$(all)" "3600 3600 3600"; chk "5 no override" "$(ls $T/run.* 2>/dev/null | wc -l)" 0
ceph_leave_rolling; chk "5 after" "$(all)" "20 20 20"; chk "5 after, central" "$(central)" 20

# 6. first roll from an older release: m2 and m3 still run a ceph.conf with 20
reset; echo 20 > $T/file.m2; echo 20 > $T/file.m3; ceph_enter_rolling
chk "6 mixed roll" "$(all)" "3600 3600 3600"
rm -f $T/file.m2 $T/run.m2; chk "6 m2 rebooted" "$(all)" "3600 3600 3600"
ceph_leave_rolling; chk "6 after" "$(all)" "20 20 20"

# 7. a mon that keeps its own value is reported
reset; echo 20 > $T/file.m3; TELL_OK=0; ceph_enter_rolling
chk "7 warned" "$(grep -c '^warn ceph: mon.m3 uses mon_osd_down_out_interval=20' $LOG)" 1
chk "7 others quiet" "$(grep -c '^warn' $LOG)" 1

# 8. the stall watchdog's sweep restores 20
reset; echo 3600 > $T/central; job done
printf 'T_cubesys_control_vip=10.0.0.10\n' > $T/bin/hex_tuning; SETTINGS_TXT=x
is_control_node(){ return 0; }; ip(){ echo "inet 10.0.0.10/24"; }; systemctl(){ :; }
timeout(){ while [[ "$1" == -* || "$1" =~ ^[0-9]+$ ]]; do shift; done; "$@"; }
HEX_SDK=hexsdk; hexsdk(){ "$@"; }
power_roll_watchdog; chk "8 watchdog" "$(all)" "20 20 20"
echo 3600 > $T/central; rm -f $ROLLING_JOB; power_roll_watchdog; chk "8 no job" "$(all)" "20 20 20"

# 9. the VIP holder ticks while it shuts down, cephfs already unmounted: the roll goes on
reset; echo 3600 > $T/central; rm -f $T/cephfs
systemctl(){ echo "systemctl $*" >> $LOG; }
power_roll_watchdog; chk "9 no cephfs" "$(all)" "3600 3600 3600"; chk "9 timer kept" "$(grep -c systemctl $LOG)" 0
reset; echo 3600 > $T/central; : > $ROLLING_JOB
power_roll_watchdog; chk "9 unreadable job" "$(all)" "3600 3600 3600"

chk "no unexpected ceph call" "$(grep unexpected $LOG)" ""
echo "PASS=$pass FAIL=$fail"
[ $fail -eq 0 ]
