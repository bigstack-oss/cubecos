#!/bin/bash
#
# health_neutron_check must see an OVN agent that has no row at all (deleted while its
# service was stopped), and the repair must restart the agent on its host. Every compute
# runs neutron-ovn-metadata-agent, neutron-ovn-vpn-agent and ovn-controller.
# Also covers vpn / ovn-controller rows that are down: the old repair looked for "False"
# in ERR_MSG, which holds the table (:-) / XXX), so it never restarted them.
#
# Agent list stubs follow 1cc output: `-f value -c Binary -c Alive -c Host` prints
# Host Alive Binary with True/False; the table prints :-) / XXX.
#
#   Run: bash test_health_neutron_missing_agents.sh
#
# shellcheck disable=SC2034  # globals read by the eval'd functions
set -u
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
SRC=${SRC:-$(dirname "${BASH_SOURCE[0]}")/../modules/sdk_health.sh}
for f in _health_neutron_missing_agents health_neutron_check _health_neutron_auto_repair health_neutron_repair ; do
    eval "$(awk -v fn="^$f\\\\(\\\\)" '$0 ~ fn {p=1} p{print} p&&/^}/{exit}' "$SRC")"
done
for f in health_neutron_check _health_neutron_auto_repair health_neutron_repair ; do
    [ "$(type -t $f)" = function ] || { echo "FAIL: $f not found in $SRC"; exit 1; }
done

pass=0 fail=0
chk(){ # description actual expected
    if [ "$2" = "$3" ] ; then
        pass=$((pass+1)); printf 'PASS %-44s -> %s\n' "$1" "$2"
    else
        fail=$((fail+1)); printf 'FAIL %-44s -> got "%s", want "%s"\n' "$1" "$2" "$3"
    fi
}

stale_api_check_repair(){ : ; }
influx_event_health(){ : ; }
_health_fail_log(){ : ; }
_ovn_metadata_stuck_hosts(){ OVN_META_STUCK="" ; return 1 ; }   # no stuck (frozen) agent
_ovn_metadata_wait_caught_up(){ : ; }
Quiet(){ : ; }
HEX_SDK=hex_sdk_stub
hex_sdk_stub(){ : ; }
CEPH=:
HEX_CFG=hex_config
cmd(){ echo "$*" >> $T/cmd ; }
is_sshable(){ ! echo " $UNREACH " | grep -q " $1 " ; }
# reads stdin like the ssh inside it does (1cc, OpenSSH 9.9p1: ssh in a while-read loop
# took the rest of the here-string after the first line)
remote_systemd_restart(){ echo "$1 $2" >> $T/restart ; cat > /dev/null ; }
# BSD wc pads its count, which the check compares as a string
wc(){ command wc "$@" | tr -d ' ' ; }
openstack_stub(){
    case "$*" in
        "network agent list -f value -c Binary -c Alive -c Host") printf '%s' "$STATS" ;;
        "network agent list -f json -c ID -c Alive") echo '[]' ;;
        "network agent list")
            echo "$STATS" | awk 'NF {printf "| id%d | x | %s | | %s | UP | %s |\n", NR, $1, ($2=="True" ? ":-)" : "XXX"), $3}' ;;
    esac
}
OPENSTACK=openstack_stub

# all three agents, alive, on each of the given hosts
rows(){ local h ; for h in "$@" ; do printf '%s\n' "$h True ovn-controller" "$h True neutron-ovn-vpn-agent" "$h True neutron-ovn-metadata-agent" ; done ; }

run(){ # <description> ; uses STATS, CUBE_NODE_COMPUTE_HOSTNAMES, UNREACH
    rm -f $T/restart $T/cmd
    HOSTNAME=cc1 ERR_CODE=0 ERR_MSG="" ERR_LOGSIZE=1
    health_neutron_check
    [ "$ERR_CODE" -eq 0 ] || _health_neutron_auto_repair 2>/dev/null
}
restarted(){ sort $T/restart 2>/dev/null | tr '\n' ',' | sed 's/,$//' ; }

UNREACH=""
CUBE_NODE_COMPUTE_HOSTNAMES=(cc1 cc2 cc3)

STATS="$(rows cc1 cc2 cc3)"
run ; chk "all agents up: ok" "$ERR_CODE" "0"
chk "all agents up: nothing restarted" "$(restarted)" ""

# issue: metadata agent on cc3 stopped, then deleted
STATS="$(rows cc1 cc2 cc3 | grep -v '^cc3 True neutron-ovn-metadata-agent$')"
run ; chk "metadata row deleted: NG 3" "$ERR_CODE" "3"
chk "metadata row deleted: restart cc3 metadata" "$(restarted)" "cc3 neutron-ovn-metadata-agent"
chk "metadata row deleted: named in ERR_MSG" "$(echo -e "$ERR_MSG" | grep -c '^neutron-ovn-metadata-agent on cc3 has no agent row$')" "1"

STATS="$(rows cc1 cc2 cc3 | grep -v '^cc2 True neutron-ovn-vpn-agent$')"
run ; chk "vpn row deleted: NG 4" "$ERR_CODE" "4"
chk "vpn row deleted: restart cc2 vpn" "$(restarted)" "cc2 neutron-ovn-vpn-agent"

STATS="$(rows cc1 cc2 cc3 | grep -v '^cc2 True ovn-controller$')"
run ; chk "ovn-controller row deleted: NG 5" "$ERR_CODE" "5"
chk "ovn-controller row deleted: restart cc2" "$(restarted)" "cc2 ovn-controller"

STATS="$(rows cc1 cc2 cc3 | sed 's/^cc2 True neutron-ovn-vpn-agent$/cc2 False neutron-ovn-vpn-agent/')"
run ; chk "vpn down: NG 4" "$ERR_CODE" "4"
chk "vpn down: restart cc2 vpn" "$(restarted)" "cc2 neutron-ovn-vpn-agent"

STATS="$(rows cc1 cc2 cc3 | sed -E 's/^(cc[23]) True neutron-ovn-vpn-agent$/\1 False neutron-ovn-vpn-agent/')"
run ; chk "vpn down on two hosts: restart both" "$(restarted)" "cc2 neutron-ovn-vpn-agent,cc3 neutron-ovn-vpn-agent"

# 3.2.0 comment on the issue: compute p1 left with only ovn-controller, c1 is control-only
CUBE_NODE_LIST_HOSTNAMES=(c1 p1 p2)
CUBE_NODE_CONTROL_HOSTNAMES=(c1)
CUBE_NODE_COMPUTE_HOSTNAMES=(p1 p2)
STATS="$(printf '%s\n' "p1 True ovn-controller" ; rows p2)"
run ; chk "p1 lost metadata+vpn: NG 3" "$ERR_CODE" "3"
chk "p1 lost metadata+vpn: restart p1 metadata" "$(restarted)" "p1 neutron-ovn-metadata-agent"
chk "only computes' gaps are listed" "$(echo -e "$ERR_MSG" | grep 'has no agent row$' | tr '\n' ',')" \
    "neutron-ovn-metadata-agent on p1 has no agent row,neutron-ovn-vpn-agent on p1 has no agent row,"

# unreachable host is skipped, the others still restarted
CUBE_NODE_COMPUTE_HOSTNAMES=(cc1 cc2 cc3)
UNREACH="cc2"
STATS="$(rows cc1 cc2 cc3 | grep -v '^cc[23] True neutron-ovn-metadata-agent$')"
run ; chk "unreachable cc2 skipped, cc3 restarted" "$(restarted)" "cc3 neutron-ovn-metadata-agent"
UNREACH=""

# api returns nothing: api error, not every agent missing
STATS=""
run ; chk "empty agent list: NG 2" "$ERR_CODE" "2"
chk "empty agent list: nothing restarted" "$(restarted)" ""

# manual repair bootstraps neutron when a row is missing, even if every row is alive
STATS="$(rows cc1 cc2 cc3 | grep -v '^cc3 True neutron-ovn-metadata-agent$')"
bootstraps(){ cat $T/cmd 2>/dev/null | grep -c 'bootstrap neutron' ; }
rm -f $T/cmd ; health_neutron_repair >/dev/null 2>&1
chk "manual repair, row missing: bootstrap" "$(bootstraps)" "1"
STATS="$(rows cc1 cc2 cc3 | sed 's/^cc2 True ovn-controller$/cc2 False ovn-controller/')"
rm -f $T/cmd ; health_neutron_repair >/dev/null 2>&1
chk "manual repair, a row down: bootstrap" "$(bootstraps)" "1"
STATS="$(rows cc1 cc2 cc3)"
rm -f $T/cmd ; health_neutron_repair >/dev/null 2>&1
chk "manual repair, all healthy: no bootstrap" "$(bootstraps)" "0"

echo "pass=$pass fail=$fail"
[ $fail -eq 0 ]
