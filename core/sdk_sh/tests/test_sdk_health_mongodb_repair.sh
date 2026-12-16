#!/bin/bash
#
# Unit test for health_mongodb_check and _health_mongodb_auto_repair (../modules/sdk_health.sh):
# the check asks this node's own mongod, and the auto repair restarts only the members that are
# down. The check used to go through the replica set, which needs a primary, so during an
# election or a lost quorum every running member reported code 1 and restarted mongod on every
# control. Self-contained, mocks $MONGODB_LOCAL, $MONGODB, $HEX_SDK, $HEX_CFG, remote_run and
# cmd. Run: bash test_sdk_health_mongodb_repair.sh
#
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

extract(){ awk -v f="^$2\\\\(\\\\)" '$0~f{p=1} p{print} p&&/^}/{exit}' "$1"; }
for f in health_mongodb_check _health_mongodb_auto_repair health_mongodb_repair ; do
    eval "$(extract "$DIR/../modules/sdk_health.sh" "$f")"
    type "$f" >/dev/null 2>&1 || { echo "FAIL: $f not extracted"; exit 1; }
done

pass=0 fail=0
chk(){ if [ "$2" = "$3" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $1: got [$2] want [$3]"; fi; }

T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
CUBE_NODE_CONTROL_HOSTNAMES=(cc1 cc2 cc3)
ERR_LOGSIZE=200
MONGODB_LOCAL=mlocal MONGODB=mset HEX_SDK=sdk HEX_CFG=cfg
_health_fail_log(){ :; }
Quiet(){ [ "$1" = -n ] && shift; "$@" >/dev/null 2>&1; }

# each node's view of the replica set in $T/view/<host>, one "<member> <stateStr>" per line;
# no file means that node's mongod is down, and REMOVED that the node was removed from the set
mlocal(){ local js="${@: -1}" v=$T/view/$HOSTNAME
    echo "local $HOSTNAME" >> $T/calls
    [ -e $v ] || return 1
    # a removed member still runs and answers, but rs.status() throws
    if grep -q '^REMOVED$' $v ; then
        case "$js" in
            *'adminCommand("ping")'*) echo 1 ; return ;;
            *'"InvalidReplicaSetConfig"'*) echo 0 ; return ;;
            *) return 1 ;;
        esac
    fi
    case "$js" in
        *'adminCommand("ping")'*) echo 1 ;;
        *'"PRIMARY").length'*) grep -c ' PRIMARY$' $v ;;
        *'"(not reachable/healthy)").length'*) grep -c ' (not reachable/healthy)$' $v ;;
        *'"(not reachable/healthy)").map'*) grep ' (not reachable/healthy)$' $v | cut -d' ' -f1 | paste -sd' ' - ;;
        *'members.length'*) wc -l < $v | tr -d ' ' ;;
        *'getUser("admin")'*) [ -e $T/norole ] && echo '{"roles":[]}' || echo '{"roles":[{"role":"readWriteAnyDatabase"}]}' ;;
    esac; }
# the replica set shell seeds from this node and answers from the primary, so it fails while
# this node's mongod is down or there is no primary; the check and the auto repair must not
# depend on it
mset(){ local p; echo "set $HOSTNAME" >> $T/calls
    [ -e $T/view/$HOSTNAME ] || return 1
    for p in cc1 cc2 cc3 ; do grep -qs "^$p:27017 PRIMARY$" $T/view/$p && break ; p= ; done
    [ -n "$p" ] || return 1
    HOSTNAME=$p mlocal "$@"; }
sdk(){ echo "sdk $HOSTNAME $*" >> $T/calls; }
cfg(){ echo "cfg $HOSTNAME $*" >> $T/calls; }
remote_run(){ local h=$1; shift; echo "rr $h $*" >> $T/calls; }
cmd(){ echo "cmd $*" >> $T/calls; }

reset(){ rm -rf $T/view $T/calls $T/norole; mkdir -p $T/view; touch $T/calls; }
view(){ local h=$1; shift; printf '%s\n' "$@" > $T/view/$h; }
run(){ HOSTNAME=$1; : > $T/calls; ERR_CODE=0; ERR_MSG=; health_mongodb_check; _health_mongodb_auto_repair; }
# the nodes whose mongod got restarted, locally or from a peer
restarted(){ { grep '^cfg .* restart_mongodb' $T/calls | cut -d' ' -f2
               grep '^rr .* restart_mongodb' $T/calls | cut -d' ' -f2
               grep -q '^cmd .*restart_mongodb' $T/calls && echo cc1 cc2 cc3 | tr ' ' '\n'; } | sort | paste -sd' ' -; }
calls(){ grep -c -- "$1" $T/calls; }

# healthy set
reset; for h in cc1 cc2 cc3 ; do view $h 'cc1:27017 SECONDARY' 'cc2:27017 PRIMARY' 'cc3:27017 SECONDARY' ; done
run cc1
chk "healthy: code" "$ERR_CODE" 0
chk "healthy: nothing restarted" "$(restarted)" ""

# cc1's mongod stopped; cc2 is primary and sees it gone, as do cc3
reset; view cc2 'cc1:27017 (not reachable/healthy)' 'cc2:27017 PRIMARY' 'cc3:27017 SECONDARY'
view cc3 'cc1:27017 (not reachable/healthy)' 'cc2:27017 PRIMARY' 'cc3:27017 SECONDARY'
run cc1
chk "own mongod down: code" "$ERR_CODE" 1
chk "own mongod down: only it restarts, here" "$(restarted)" "cc1"
chk "own mongod down: its keyfile fixed here" "$(calls '^sdk cc1 mongodb_repair_keyfile_ownership')" 1
chk "own mongod down: no peer touched" "$(calls '^rr ')" 0
chk "own mongod down: no tier-wide command" "$(calls '^cmd ')" 0
run cc2
chk "peer down, primary here: code" "$ERR_CODE" 4
chk "peer down, primary here: only the peer restarts" "$(restarted)" "cc1"

# election under way: every member up, none primary yet
reset; for h in cc1 cc2 cc3 ; do view $h 'cc1:27017 SECONDARY' 'cc2:27017 SECONDARY' 'cc3:27017 SECONDARY' ; done
run cc1
chk "election: code" "$ERR_CODE" 2
chk "election: nothing restarted" "$(restarted)" ""

# old primary cc2 stopped, the election not over yet
reset; view cc1 'cc1:27017 SECONDARY' 'cc2:27017 (not reachable/healthy)' 'cc3:27017 SECONDARY'
view cc3 'cc1:27017 SECONDARY' 'cc2:27017 (not reachable/healthy)' 'cc3:27017 SECONDARY'
run cc3
chk "primary lost: code" "$ERR_CODE" 2
chk "primary lost: only the old primary restarts" "$(restarted)" "cc2"

# quorum lost: cc1 and cc3 stopped, cc2 alone
reset; view cc2 'cc1:27017 (not reachable/healthy)' 'cc2:27017 SECONDARY' 'cc3:27017 (not reachable/healthy)'
run cc2
chk "quorum lost, survivor: code" "$ERR_CODE" 2
chk "quorum lost, survivor: only the stopped members restart" "$(restarted)" "cc1 cc3"
run cc3
chk "quorum lost, stopped member: code" "$ERR_CODE" 1
chk "quorum lost, stopped member: only itself restarts" "$(restarted)" "cc3"

# cc3 removed from the replica set (rs.remove): its mongod still runs, the others list only two
reset; for h in cc1 cc2 ; do view $h 'cc1:27017 SECONDARY' 'cc2:27017 PRIMARY' ; done; view cc3 REMOVED
run cc3
chk "removed member: code" "$ERR_CODE" 6
chk "removed member: only it restarts (and joins again)" "$(restarted)" "cc3"
chk "removed member: no peer touched" "$(calls '^rr ')" 0
run cc2
chk "removed member, its peer: code" "$ERR_CODE" 3
chk "removed member, its peer: nothing restarted" "$(restarted)" ""

# the replica set shell (needs a primary) is used by none of the above
reset; view cc2 'cc1:27017 (not reachable/healthy)' 'cc2:27017 SECONDARY' 'cc3:27017 (not reachable/healthy)'
run cc2
chk "no primary: replica set shell unused" "$(calls '^set ')" 0

# admin lacks the role: granted, nothing restarted
reset; for h in cc1 cc2 cc3 ; do view $h 'cc1:27017 PRIMARY' 'cc2:27017 SECONDARY' 'cc3:27017 SECONDARY' ; done; touch $T/norole
run cc1
chk "role missing: code" "$ERR_CODE" 5
chk "role missing: role granted" "$(calls '^sdk cc1 mongodb_add_read_write_role')" 1
chk "role missing: nothing restarted" "$(restarted)" ""

# the operator's repair (cluster check_repair) still restarts the whole tier
reset; HOSTNAME=cc1; : > $T/calls
health_mongodb_repair
chk "operator repair: whole tier restarted" "$(restarted)" "cc1 cc2 cc3"

echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
