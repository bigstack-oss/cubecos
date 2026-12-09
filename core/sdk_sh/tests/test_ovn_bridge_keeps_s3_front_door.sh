#!/bin/bash
#
# Unit test for ovn_bridge_phy_port_add_v4 in ../modules/sdk_ovn.sh.
#
# It clears every port of the provider bridge but the physical one and the OVN patch port. The S3
# front door's port (s3fd0, sdk_s3_front_door.sh) lives on that bridge and must survive it, or a
# neutron commit would remove the front door until its own module commits again.
#
# Self-contained: extracts only the function and stubs the commands it runs.
#   Run: bash test_ovn_bridge_keeps_s3_front_door.sh   (exit 0 = pass)
#
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="${SDK_OVN_SH:-$DIR/../modules/sdk_ovn.sh}"

fn="$(awk '/^ovn_bridge_phy_port_add_v4\(\)/{f=1} f{print} f&&/^}/{exit}' "$SRC")"
[ -n "$fn" ] || { echo "FAIL: ovn_bridge_phy_port_add_v4 not extracted"; exit 1; }
eval "$fn"

pass=0 fail=0
chk() { if [ "$2" = "$3" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $1: got [$2] want [$3]"; fi; }

LOG=$(mktemp)
trap 'rm -f "$LOG"' EXIT

VSCTL=vsctl_stub
IP_CMD=ip_stub
ROUTE_CMD=true
GetParentIfname() { echo ""; }
ip() { return 0; }
ip_stub() { return 0; }
sleep() { :; }
cat() { echo 1500; }
vsctl_stub() {
    echo "$*" >> "$LOG"
    [ "$1" = list-ports ] && printf 'eth1\nstale0\ns3fd0\npatch-provnet-abc-to-br-int\n'
    return 0
}

ovn_bridge_phy_port_add_v4 provider eth1
chk "stale port removed" "$(grep -cx -- '--if-exists del-port provider stale0' "$LOG")" 1
chk "front door kept" "$(grep -c -- 'del-port provider s3fd0' "$LOG")" 0
chk "patch port kept" "$(grep -c -- 'del-port provider patch-provnet' "$LOG")" 0
chk "physical port added" "$(grep -cx -- '--may-exist add-port provider eth1' "$LOG")" 1

echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
