#!/bin/bash
# Stubbed responses follow the 1cc run measured on a CubeCOS 3.3.0 dev node,
# OpenSearch Dashboards 3.9.0 (1cc CUBE_3.3.0_20261201):
# _alias/.kibana -> {"error":"alias [.kibana] missing","status":404}, HTTP 404;
# _cat/indices/.kibana_1?h=creation.date -> 1796145079178;
# stuck api/status -> 503 "OpenSearch Dashboards server is not ready yet";
# healthy / -> 404.
# Self-contained: extract functions and stub their dependencies; no cluster needed.
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="${SDK_HEALTH_SRC:-$DIR/../modules/sdk_health.sh}"
ERRCODES_SRC="${ERRCODES_SRC:-$DIR/../modules/errcodes}"
src="$(cat "$SRC")"
for f in health_opensearch-dashboards_check health_opensearch-dashboards_repair \
    health_errcode_lookup _health_dashboards_http _health_dashboards_lost_alias \
    _health_dashboards_restart_repair _health_dashboards_alias_repair \
    _health_opensearch-dashboards_auto_repair ; do
    fn="$(echo "$src" | awk -v name="$f" '$0 ~ "^" name "\\(\\)" {found=1} found {print} found && /^}/ {exit}')"
    if [ -n "$fn" ] ; then
        eval "$fn"
    else
        case "$f" in
            _*) continue ;;
        esac
        echo "FAIL: $f not extracted"
        exit 1
    fi
done
# Missing helpers on the old source must produce assertion failures, not errors.
for f in _health_opensearch-dashboards_auto_repair _health_dashboards_restart_repair \
    _health_dashboards_alias_repair ; do
    declare -F "$f" >/dev/null || eval "$f() { return 0 ; }"
done
lookup="$(declare -f health_errcode_lookup)"

pass=0 fail=0
chk() { if [ "$2" = "$3" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $1: got [$2] want [$3]"; fi; }
LOG=$(mktemp)
trap 'rm -f "$LOG"' EXIT

is_remote_running() { case " $DOWN " in *" $1 "*) return 1 ;; esac ; return 0 ; }
remote_systemd_restart() {
    echo "restart $*" >> "$LOG"
    if [ "$1" = "$HOSTNAME" ] && [ "$RECOVER_ON_RESTART" = 1 ] ; then
        printf -v "STATUS_$1" '%s' 200
    fi
}
# Dashboards listens on each node's loopback, so the probe runs there over ssh and
# prints curl's %{http_code}: 200, 503 when stuck, 000 when nothing answers.
remote_run() {
    local node=$1 var="STATUS_$1"
    shift
    echo "remote_run $node $*" >> "$LOG"
    case "$*" in
        *" http://127.0.0.1:5601/opensearch-dashboards/api/status") printf '%s' "${!var}" ;;
        *) echo "unexpected remote command: $*" >&2 ; return 1 ;;
    esac
}
log_error() { echo "error $*" >> "$LOG" ; }
_health_fail_log() { : ; }
opensearch_ops_reqid_search() { echo "reqid_search" >> "$LOG" ; }
sleep() { : ; }
curl_stub() {
    local arg url="" write=0 node var code
    for arg in "$@" ; do
        case "$arg" in
            http://*|https://*) url=$arg ;;
            -w) write=1 ;;
        esac
    done
    echo "curl $*" >> "$LOG"
    case "$url" in
        */_alias/.kibana) code=$ALIAS_CODE ;;
        */.kibana) code=$KIBANA_CODE ;;
        */_cat/indices/.kibana_1\?h=creation.date)
            [ -n "$K1_CREATED_MS" ] || return 22
            echo "$K1_CREATED_MS"
            return 0 ;;
        */_cat/indices/.kibana_\*\?h=index)
            printf '%s\n' $INDICES
            return 0 ;;
        */_aliases)
            echo "POST $*" >> "$LOG"
            echo "$ALIASES_REPLY"
            return 0 ;;
        *) echo "unexpected URL: $url" >&2 ; return 22 ;;
    esac
    [ "$write" = 0 ] || printf '%s' "$code"
    [ "$code" != 000 ] || return 7
    return 0
}

# Variables read by extracted functions and indirect STATUS_<node> lookups.
# shellcheck disable=SC2034
CURL=curl_stub ERR_LOGSIZE=50 CUBE_NODE_CONTROL_HOSTNAMES=(c1 c2 c3)
NOW=$(date +%s)
reset() {
    # shellcheck disable=SC2034
    HOSTNAME=c1 STATUS_c1=200 STATUS_c2=200 STATUS_c3=200
    DOWN="" ALIAS_CODE=200 KIBANA_CODE=404 K1_CREATED_MS=$(((NOW - 7200) * 1000))
    INDICES=".kibana_1 .kibana_task_manager_1"
    ALIASES_REPLY='{"acknowledged":true}' RECOVER_ON_RESTART=0
    : > "$LOG"
}
stuck() {
    reset
    # shellcheck disable=SC2034
    STATUS_c1=503 STATUS_c2=503 STATUS_c3=503
    ALIAS_CODE=404 RECOVER_ON_RESTART=1
}
check() { ERR_CODE=0 ; ERR_MSG="" ; ERR_LOG="" ; : > "$LOG" ; health_opensearch-dashboards_check ; }
repair() { : > "$LOG" ; health_opensearch-dashboards_repair ; }
posts() { grep -c '^POST ' "$LOG" ; }
restarts() { grep -c '^restart ' "$LOG" ; }

# 1. Healthy via the basePath, with no repair needed.
reset
check
chk "1 code" "$ERR_CODE" 0
repair
chk "1 restarts" "$(restarts)" 0
chk "1 posts" "$(posts)" 0

# 2. HTTP 503 reports not ready but does not restart when the alias exists.
reset
STATUS_c2=503
check
chk "2 code" "$ERR_CODE" 3
chk "2 message" "$ERR_MSG" 'opensearch-dashboards on c2 is not ready (HTTP 503)\n'
chk "2 log" "$ERR_LOG" /var/log/opensearch-dashboards/opensearch-dashboards.log
repair
chk "2 restarts" "$(restarts)" 0
chk "2 posts" "$(posts)" 0

# 3. No HTTP response restarts only the affected node.
reset
STATUS_c2=000
check
chk "3 code" "$ERR_CODE" 2
chk "3 message" "$ERR_MSG" "opensearch-dashboards on c2 doesn't respond\\n"
chk "3 log" "$ERR_LOG" 'netstat -tunpl | grep 5601'
repair
chk "3 restart" "$(grep '^restart ' "$LOG")" 'restart c2 opensearch-dashboards'
chk "3 posts" "$(posts)" 0

# 4. Restore a lost alias, restart locally, then import saved objects after 200.
stuck
repair
chk "4 posts" "$(posts)" 1
chk "4 action" "$(grep '^POST ' "$LOG" | grep -cF '{"actions":[{"add":{"index":".kibana_1","alias":".kibana"}}]}')" 1
chk "4 restart" "$(grep '^restart ' "$LOG")" 'restart c1 opensearch-dashboards'
chk "4 import" "$(grep -c '^reqid_search$' "$LOG")" 1
chk "4 import after restart" "$(awk '/^restart /{r=NR} /^reqid_search$/{i=NR} END{print (r && i>r)}' "$LOG")" 1

# 5. A first migration is still within the age guard.
stuck
K1_CREATED_MS=$(((NOW - 30) * 1000))
repair
chk "5 posts" "$(posts)" 0
chk "5 restarts" "$(restarts)" 0

# 6. An OpenSearch failure is not evidence that an alias is missing.
for code in 503 000 ; do
    stuck
    ALIAS_CODE=$code
    repair
    chk "6 $code posts" "$(posts)" 0
    chk "6 $code restarts" "$(restarts)" 0
done

# An error on the .kibana lookup is not evidence of "no such index" either.
stuck
KIBANA_CODE=000
repair
chk "6 .kibana 000 posts" "$(posts)" 0

# 7. An absent .kibana_1 cannot be recovered this way.
stuck
K1_CREATED_MS=""
repair
chk "7 posts" "$(posts)" 0
chk "7 restarts" "$(restarts)" 0

# 8. A failed alias update stops before restarting Dashboards.
stuck
ALIASES_REPLY='{"acknowledged":false}'
repair
rc=$?
chk "8 return nonzero" "$((rc != 0))" 1
chk "8 posts" "$(posts)" 1
chk "8 restarts" "$(restarts)" 0
chk "8 import" "$(grep -c '^reqid_search$' "$LOG")" 0
chk "8 reply logged" "$(grep -cF 'error opensearch-dashboards failed to restore the .kibana alias: {"acknowledged":false}' "$LOG")" 1

# 9. Only the first control node auto repairs code 3.
stuck
ERR_CODE=3
_health_opensearch-dashboards_auto_repair
chk "9 first control posts" "$(posts)" 1
stuck
HOSTNAME=c2 ERR_CODE=3
_health_opensearch-dashboards_auto_repair
chk "9 second control posts" "$(posts)" 0
chk "9 second control restarts" "$(restarts)" 0
stuck
ERR_CODE=2
_health_opensearch-dashboards_auto_repair
chk "9 code 2 posts" "$(posts)" 0
chk "9 code 2 restarts" "$(restarts)" 0

# 9b. Auto repair of code 3 runs the alias repair alone: a control that does not
# answer is left to the manual repair.
stuck
STATUS_c2=000 ERR_CODE=3
_health_opensearch-dashboards_auto_repair
chk "9b posts" "$(posts)" 1
chk "9b restart" "$(grep '^restart ' "$LOG")" 'restart c1 opensearch-dashboards'

# 9c. Each repair runs on its own.
stuck
STATUS_c2=000
_health_dashboards_restart_repair
chk "9c restart repair restart" "$(grep '^restart ' "$LOG")" 'restart c2 opensearch-dashboards'
chk "9c restart repair posts" "$(posts)" 0
stuck
# shellcheck disable=SC2034
STATUS_c2=000
_health_dashboards_alias_repair
chk "9c alias repair posts" "$(posts)" 1
chk "9c alias repair restart" "$(grep '^restart ' "$LOG")" 'restart c1 opensearch-dashboards'
chk "9c alias repair import" "$(grep -c '^reqid_search$' "$LOG")" 1

# 10. A newer .kibana_N that survived gets the alias, not .kibana_1: pointing it at
# .kibana_1 would make Dashboards try to create the existing next index again.
stuck
INDICES=".kibana_1 .kibana_9 .kibana_10 .kibana_task_manager_1"
repair
chk "10 newest" "$(grep '^POST ' "$LOG" | grep -cF '{"actions":[{"add":{"index":".kibana_10","alias":".kibana"}}]}')" 1

# 11. Dashboards still not ready after the wait: report failure, skip the import.
stuck
RECOVER_ON_RESTART=0
repair
rc=$?
chk "11 return nonzero" "$((rc != 0))" 1
chk "11 import" "$(grep -c '^reqid_search$' "$LOG")" 0
chk "11 logged" "$(grep -c '^error .*not ready 120s' "$LOG")" 1

# 12. errcodes needs Bash 4 associative arrays; keep this fixture Bash 3 compatible.
if bash -c '[[ ${BASH_VERSINFO[0]} -ge 4 ]]' ; then
    descriptions=$(bash -c '
        PROG=test
        declare -A ERR_CODE
        . "$1"
        eval "$2"
        health_errcode_lookup opensearch-dashboards 3
        echo
        health_errcode_lookup opensearch-dashboards 2
    ' _ "$ERRCODES_SRC" "$lookup")
    chk "12 descriptions" "$descriptions" "$(printf 'not ready\nport not responding')"
else
    echo 'SKIP: errcodes lookup requires Bash >= 4'
fi

# Additional guards: a concrete .kibana, invalid dates, and stopped nodes.
stuck
KIBANA_CODE=200
repair
chk "concrete .kibana posts" "$(posts)" 0
stuck
K1_CREATED_MS=invalid
repair
chk "invalid creation date posts" "$(posts)" 0
reset
DOWN=c2
check
chk "not running code" "$ERR_CODE" 1
chk "not running still probed" "$(grep -c '^remote_run c2 .*http://127.0.0.1:5601/opensearch-dashboards/api/status$' "$LOG")" 1
if declare -F _health_dashboards_http >/dev/null ; then
    reset
    STATUS_c1=""
    chk "empty HTTP output" "$(_health_dashboards_http c1)" 000
    STATUS_c1=000
    chk "single 000 code" "$(_health_dashboards_http c1)" 000
fi

echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
