#!/bin/bash
#
# Test for the air-gap simulation in ../modules/sdk_network.sh (#1272), with the real nft
# and iptables in a network namespace of its own; a veth peer plays the public host.
#
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
[ -n "$IN_NS" ] || IN_NS=1 exec unshare -rn bash "$DIR/$(basename "$0")"
T=$(mktemp -d) ; unshare -n sleep 60 & PEER=$!
trap '{ kill $PEER; wait $PEER; } 2>/dev/null; rm -rf "$T"' EXIT
fail=0
chk(){ [ "$2" = "$3" ] && echo "  ok  $1" || { fail=1; echo "FAIL: $1: got [$2] want [$3]"; } ; }
reach(){ ping -c1 -W1 "$1" >/dev/null 2>&1 && echo open || echo blocked ; }
drops(){ nft list table ip cube_airgap | sed -n 's/.*counter packets \([0-9]*\).*/\1/p' ; }

sed "s|/etc/appliance/state/airgap_sim|$T/marker|" "$DIR/../modules/sdk_network.sh" > "$T/lib.sh"
PROG=test ; source "$T/lib.sh"
sleep 0.5 ; peer="nsenter -t $PEER -n"
ip link add v0 type veth peer name v1 ; ip link set v1 netns $PEER
for a in 8.8.8 10.9.9 ; do ip addr add $a.1/24 dev v0 ; $peer ip addr add $a.8/24 dev v1 ; done
ip link set v0 up ; $peer ip link set v1 up
for i in $(seq 20) ; do [ "$(reach 8.8.8.8)" = open ] && break ; done
chk "public host answers before" "$(reach 8.8.8.8)" open

airgap_sim_apply
chk "public blocked, private open" "$(reach 8.8.8.8) $(reach 10.9.9.8)" "blocked open"
chk "replies to a public host pass" "$($peer ping -c1 -W1 8.8.8.1 >/dev/null 2>&1 && echo y)" y
airgap_sim_apply ; iptables-save | iptables-restore
chk "count survives a re-apply and an iptables-restore" "$(drops)" 1
chk "still blocked" "$(reach 8.8.8.8)" blocked
airgap_sim_clear
chk "clear opens it and removes the marker" "$(reach 8.8.8.8) $(ls "$T" | grep -c marker)" "open 0"
exit $fail
