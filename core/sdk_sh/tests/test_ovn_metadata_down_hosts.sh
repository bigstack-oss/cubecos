#!/bin/bash
#
# The two callers that turn `network agent list -f value -c Binary -c Alive -c Host`
# into the hosts of Alive=False metadata agents (../modules/sdk_ovn.sh):
#   _ovn_metadata_stuck_hosts     -- cluster check / auto-repair
#   _ovn_metadata_wait_caught_up  -- manual repair
# They must hand _ovn_metadata_classify host names, never the binary name.
# The client prints the columns as Host Alive Binary (#2167).
#
#   Run: bash test_ovn_metadata_down_hosts.sh
#
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="$DIR/../modules/sdk_ovn.sh"
for f in _ovn_metadata_down_hosts _ovn_metadata_stuck_hosts _ovn_metadata_wait_caught_up ; do
    eval "$(awk "/^$f\(\)/{f=1} f{print} f&&/^}/{exit}" "$SRC")"
done
for f in _ovn_metadata_stuck_hosts _ovn_metadata_wait_caught_up ; do
    [ "$(type -t $f)" = function ] || { echo "FAIL: $f not found in $SRC"; exit 1; }
done
pass=0 fail=0
chk(){ # description actual expected
    if [ "$2" = "$3" ] ; then
        pass=$((pass+1)); printf 'PASS %-46s -> %s\n' "$1" "$2"
    else
        fail=$((fail+1)); printf 'FAIL %-46s -> got "%s", want "%s"\n' "$1" "$2" "$3"
    fi
}

# record what the callers pass on; nothing catching up, so the wait returns at once
# shellcheck disable=SC2034  # read by the sourced functions
_ovn_metadata_classify() { echo "$1" | xargs > $T/hosts; OVN_META_STUCK="$1" OVN_META_CATCHING= ; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fake_openstack() { echo "$AGENTS"; }
# shellcheck disable=SC2034  # read by the sourced functions
OPENSTACK=fake_openstack

# two metadata agents down; a down VPN agent on cc4 is not a metadata agent
LIST='cc1 True neutron-ovn-metadata-agent
cc2 False neutron-ovn-metadata-agent
cc3 False neutron-ovn-metadata-agent
cc4 False neutron-ovn-vpn-agent'

_ovn_metadata_stuck_hosts "$LIST"
chk "stuck_hosts: down metadata hosts"    "$(cat $T/hosts)" "cc2 cc3"

: > $T/hosts
AGENTS=$LIST _ovn_metadata_wait_caught_up 5
chk "wait_caught_up: down metadata hosts" "$(cat $T/hosts)" "cc2 cc3"

: > $T/hosts
AGENTS='cc1 True neutron-ovn-metadata-agent' _ovn_metadata_wait_caught_up 5
chk "all alive: nothing to wait for"    "$(cat $T/hosts)" ""

echo "pass=$pass fail=$fail"
[ $fail -eq 0 ]
