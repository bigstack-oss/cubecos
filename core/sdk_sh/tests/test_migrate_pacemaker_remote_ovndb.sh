#!/bin/bash
#
# Unit test for migrate_pacemaker_remote_ovndb in ../modules/sdk_migrate.sh (#2530).
# Before the #kind rule on ovndb_servers-clone, a compute node ran a copy of the OVN NB/SB
# databases while a control node was down and kept the files in /etc/ovn afterwards. The
# migration removes them once per firmware, on a pure compute node only: a control node's
# /etc/ovn holds its live databases. A copy that still runs here keeps its files and leaves
# no marker, so the next boot retries; the call itself always returns 0.
#
# Self-contained: extracts just this function, points /etc/ovn at a temp dir and mocks
# is_pure_compute_node, ps and log_warning, so it needs no cluster.
# Run: bash test_migrate_pacemaker_remote_ovndb.sh
#
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="$DIR/../modules/sdk_migrate.sh"

T=$(mktemp -d)
LOG=$T/log
OVN=$T/etc/ovn

body="$(awk '/^migrate_pacemaker_remote_ovndb\(\)/{p=1} p{print} p&&/^}/{exit}' "$SRC")"
[ -n "$body" ] || { echo "FAIL: migrate_pacemaker_remote_ovndb not extracted"; exit 1; }
eval "${body//\/etc\/ovn/$OVN}"

pass=0 fail=0
chk(){ if [ "$2" = "$3" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $1: got [$2] want [$3]"; fi; }
marked(){ [ -f "$STATE_DIR/pacemaker_remote_ovndb_removed" ] && echo y || echo n; }
left(){ ls -A "$OVN" | tr '\n' ' ' ; }

ROLE=compute
is_pure_compute_node(){ [ "$ROLE" = compute ] ; }
ps(){ cat $T/ps ; }
log_warning(){ echo "warning $*" >> $LOG ; }
STATE_DIR=$T/state; mkdir -p $STATE_DIR

LEFTOVERS="ovnnb_db.db ovnsb_db.db ovnnb-active.conf ovnsb-active.conf .ovnnb_db.db.~lock~ .ovnsb_db.db.~lock~"
reset(){
    : > $LOG ; rm -f "$STATE_DIR/pacemaker_remote_ovndb_removed" ; ROLE=$1 ; : > $T/ps
    rm -rf $OVN ; mkdir -p $OVN
    [ "$2" = files ] || return 0
    for f in $LEFTOVERS ; do echo x > $OVN/$f ; done
    echo keep > $OVN/unrelated.conf
}
COPY="/usr/sbin/ovsdb-server $OVN/ovnnb_db.db -vconsole:off --remote=punix:/var/run/ovn/ovnnb_db.sock --sync-from=tcp:10.0.0.10:6641"

# 1. pure compute, leftovers, no copy running: all six go, nothing else, marked
reset compute files
migrate_pacemaker_remote_ovndb ; rc=$?
chk "1 rc"              "$rc"        "0"
chk "1 only leftovers"  "$(left)"    "unrelated.conf "
chk "1 marked"          "$(marked)"  "y"
chk "1 no warning"      "$(wc -l < $LOG)" "0"
# the marker makes a later call a no-op, even with a file back
echo x > $OVN/ovnnb_db.db
migrate_pacemaker_remote_ovndb
chk "1 marker stops it" "$(left)"    "ovnnb_db.db unrelated.conf "

# 2. pure compute, a copy still runs: files kept, not marked, rc 0; retried once it stops
reset compute files
echo "$COPY" > $T/ps
migrate_pacemaker_remote_ovndb ; rc=$?
chk "2 rc"              "$rc"        "0"
chk "2 files kept"      "$(ls -A $OVN | wc -l)" "7"
chk "2 not marked"      "$(marked)"  "n"
chk "2 warned"          "$(grep -c 'still runs here' $LOG)" "1"
: > $T/ps
migrate_pacemaker_remote_ovndb
chk "2 retried"         "$(left)"    "unrelated.conf "
chk "2 marked"          "$(marked)"  "y"

# 3. the other ovsdb-server on a compute node (OVS's conf.db) is not a copy
reset compute files
echo "ovsdb-server /etc/openvswitch/conf.db -vconsole:emer --remote=punix:/var/run/openvswitch/db.sock" > $T/ps
migrate_pacemaker_remote_ovndb
chk "3 conf.db ignored" "$(left)"    "unrelated.conf "
chk "3 marked"          "$(marked)"  "y"

# 4. control node (live databases): nothing removed, not marked, rc 0
reset control files
migrate_pacemaker_remote_ovndb ; rc=$?
chk "4 rc"              "$rc"        "0"
chk "4 files kept"      "$(ls -A $OVN | wc -l)" "7"
chk "4 not marked"      "$(marked)"  "n"

# 5. pure compute that never ran a copy (a fresh install): marked, rc 0
reset compute none
migrate_pacemaker_remote_ovndb ; rc=$?
chk "5 rc"              "$rc"        "0"
chk "5 marked"          "$(marked)"  "y"

rm -rf "$T" 2>/dev/null
echo "----" ; echo "PASS=$pass FAIL=$fail"
[ "$fail" -eq 0 ] && { echo "OK: migrate_pacemaker_remote_ovndb" ; exit 0 ; } || exit 1
