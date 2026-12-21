#!/bin/bash
#
# Unit test for migrate_ironic_db and migrate_ironic_inspector_retire in
# ../modules/sdk_migrate.sh.
# migrate_ironic_db runs the schema upgrade, then ironic's online data migrations, which
# move nodes enrolled under ironic-inspector to the built-in "agent" inspect interface,
# then moves the nodes those leave behind. The marker records only a run where all of it
# succeeded: a failed step leaves no marker (the next Commit() retries) and still returns
# 0. Compute nodes run nothing. migrate_ironic_inspector_retire removes the inspector's
# keystone service, user and database once per control node, and records it only once
# keystone lists neither the service nor the user.
#
# Self-contained: extracts just these functions and mocks su/mariadb/keystone, so it needs
# no cluster and no database.  Run: bash test_migrate_ironic_db.sh [sdk_migrate.sh]
#
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="${1:-$DIR/../modules/sdk_migrate.sh}"

for f in migrate_ironic_db migrate_ironic_inspector_retire ; do
    body="$(awk "/^$f\(\)/{p=1} p{print} p&&/^}/{exit}" "$SRC")"
    [ -n "$body" ] || { echo "FAIL: $f not extracted"; exit 1; }
    eval "$body"
done

LOG=$(mktemp)
pass=0 fail=0
chk(){ if [ "$2" = "$3" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $1: got [$2] want [$3]"; fi; }
calls(){ awk '{print $1}' "$LOG" | paste -sd' ' - ; }
marked(){ [ -f "$STATE_DIR/$1" ] && echo y || echo n; }

# --- mocks: every command is logged as one line "<what> <args>"; FAIL_ON names the
# step that fails
ROLE=control FAIL_ON=
is_control_node(){ [ "$ROLE" = control ] ; }
su(){
    local what=other
    case "$*" in
        *"ironic-dbsync"*" upgrade"*) what=upgrade ;;
        *"ironic-dbsync"*" online_data_migrations"*) what=online ;;
    esac
    echo "$what $*" >> "$LOG"
    [ "$what" != "$FAIL_ON" ]
}
mysql_mock(){
    local what=sql
    case "$*" in
        *"provision_state = 'inspect failed'"*) what=sql-fail-inspecting ;;
        *"SET inspect_interface = 'agent'"*) what=sql-agent ;;
        *"DROP DATABASE IF EXISTS ironic_inspector"*) what=sql-dropdb ;;
        *"DROP USER"*) what=sql-dropuser ;;
        *"FLUSH"*) what=sql-flush ;;
    esac
    echo "$what $*" >> "$LOG"
    [ "$what" != "$FAIL_ON" ]
}
MYSQL=mysql_mock
_migrate_os_retire_keystone(){ echo "keystone $*" >> "$LOG" ; }
USERS="ironic" SERVICES="baremetal"
openstack_mock(){
    local what=userlist out=$USERS
    [ "$1 $2" = "service list" ] && what=servicelist out=$SERVICES
    echo "$what $*" >> "$LOG"
    [ "$what" != "$FAIL_ON" ] || return 1
    echo "$out"
}
OPENSTACK=openstack_mock
STATE_DIR=$(mktemp -d)
BIN=$(mktemp -d)
printf 'T_cubesys_domain=default\n' > "$BIN/hex_tuning"
PATH="$BIN:$PATH"

reset(){ : > "$LOG" ; rm -f "$STATE_DIR"/* ; ROLE=$1 FAIL_ON=$2 USERS=ironic SERVICES=baremetal ; }

# 1. control, everything succeeds: upgrade, online migrations, the two updates, marked;
#    the next call does nothing
reset control ""
migrate_ironic_db ; rc=$?
chk "1 rc"                 "$rc"        "0"
chk "1 order"              "$(calls)"   "upgrade online sql-fail-inspecting sql-agent"
chk "1 marked"             "$(marked ironic_db_migrated)" "y"
chk "1 fails only the ones mid-inspection" \
    "$(grep -c "WHERE inspect_interface = 'inspector' AND provision_state IN ('inspecting', 'inspect wait')" "$LOG")" "1"
: > "$LOG"
migrate_ironic_db
chk "1 no re-run"          "$(calls)"   ""

# 2. the schema upgrade fails: nothing after it runs, not marked, rc 0, retried
reset control upgrade
migrate_ironic_db ; rc=$?
chk "2 rc"                 "$rc"        "0"
chk "2 stops at upgrade"   "$(calls)"   "upgrade"
chk "2 not marked"         "$(marked ironic_db_migrated)" "n"
FAIL_ON= ; : > "$LOG"
migrate_ironic_db
chk "2 retried in full"    "$(calls)"   "upgrade online sql-fail-inspecting sql-agent"
chk "2 marked once it succeeds" "$(marked ironic_db_migrated)" "y"

# 3. the online migrations fail: the leftover updates do not run, not marked
reset control online
migrate_ironic_db ; rc=$?
chk "3 rc"                 "$rc"        "0"
chk "3 stops at online"    "$(calls)"   "upgrade online"
chk "3 not marked"         "$(marked ironic_db_migrated)" "n"

# 4. an update fails: not marked
reset control sql-agent
migrate_ironic_db ; rc=$?
chk "4 rc"                 "$rc"        "0"
chk "4 not marked"         "$(marked ironic_db_migrated)" "n"

# 5. compute node: marked without running anything, even if a step would fail
reset compute upgrade
migrate_ironic_db ; rc=$?
chk "5 rc"                 "$rc"        "0"
chk "5 nothing run"        "$(calls)"   ""
chk "5 marked"             "$(marked ironic_db_migrated)" "y"

# 6. retire on a control: keystone service and user, database, both grants; once
reset control ""
migrate_ironic_inspector_retire ; rc=$?
chk "6 rc"                 "$rc"        "0"
chk "6 order"              "$(calls)"   "keystone sql-dropdb sql-dropuser sql-dropuser sql-flush servicelist userlist"
chk "6 keystone args"      "$(grep ^keystone "$LOG")" "keystone baremetal-introspection ironic-inspector"
chk "6 both grants"        "$(grep -c "'ironic-inspector'@'%'\|'ironic-inspector'@'localhost'" "$LOG")" "2"
chk "6 service list args"  "$(grep ^servicelist "$LOG")" "servicelist service list -f value -c Type"
chk "6 user list args"     "$(grep ^userlist "$LOG")" "userlist user list --domain default -f value -c Name"
chk "6 marked"             "$(marked ironic_inspector_retired)" "y"
: > "$LOG"
migrate_ironic_inspector_retire
chk "6 no re-run"          "$(calls)"   ""

# 7. retire on a compute: nothing
reset compute ""
migrate_ironic_inspector_retire ; rc=$?
chk "7 rc"                 "$rc"        "0"
chk "7 nothing run"        "$(calls)"   ""

# 8. retire, but keystone still lists the user: not marked, and the next run tries again
reset control ""
USERS="$(printf 'ironic\nironic-inspector')"
migrate_ironic_inspector_retire ; rc=$?
chk "8 rc"                 "$rc"        "0"
chk "8 not marked"         "$(marked ironic_inspector_retired)" "n"
: > "$LOG" ; USERS=ironic
migrate_ironic_inspector_retire
chk "8 retried"            "$(calls)"   "keystone sql-dropdb sql-dropuser sql-dropuser sql-flush servicelist userlist"
chk "8 marked on retry"    "$(marked ironic_inspector_retired)" "y"

# 9. retire, keystone does not answer the user list: not marked
reset control userlist
migrate_ironic_inspector_retire ; rc=$?
chk "9 rc"                 "$rc"        "0"
chk "9 not marked"         "$(marked ironic_inspector_retired)" "n"

# 10. retire, but keystone still lists the service: not marked, and the next run tries again
reset control ""
SERVICES="$(printf 'baremetal\nbaremetal-introspection')"
migrate_ironic_inspector_retire ; rc=$?
chk "10 rc"                "$rc"        "0"
chk "10 not marked"        "$(marked ironic_inspector_retired)" "n"
: > "$LOG" ; SERVICES=baremetal
migrate_ironic_inspector_retire
chk "10 retried"           "$(calls)"   "keystone sql-dropdb sql-dropuser sql-dropuser sql-flush servicelist userlist"
chk "10 marked on retry"   "$(marked ironic_inspector_retired)" "y"

# 11. retire, keystone does not answer the service list: not marked
reset control servicelist
migrate_ironic_inspector_retire ; rc=$?
chk "11 rc"                "$rc"        "0"
chk "11 not marked"        "$(marked ironic_inspector_retired)" "n"

rm -rf "$LOG" "$STATE_DIR" "$BIN" 2>/dev/null
echo "----" ; echo "PASS=$pass FAIL=$fail"
[ "$fail" -eq 0 ] && { echo "OK: migrate_ironic_db / migrate_ironic_inspector_retire" ; exit 0 ; } || exit 1
