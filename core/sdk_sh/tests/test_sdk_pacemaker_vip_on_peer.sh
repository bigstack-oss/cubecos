#!/bin/bash
#
# Unit test for what config_pacemaker's CommitLast asks on the master (#2531), both in
# ../modules.pre/sdk_pacemaker.sh:
#  - pacemaker_vip_on_peer: 0 only when pacemaker says the vip runs on another control node.
#    On 0 the master leaves the vip there; on anything else it takes the vip over, so no
#    answer, a stopped vip and a vip on this node must all be non-zero.
#  - pacemaker_node_cleanup: clears this node's failed operations, and only this node's.
#
# Self-contained: extracts the functions and stubs crm_resource and pcs. The crm_resource
# outputs are pacemaker 2.1.11's.
#
#   Run: bash test_sdk_pacemaker_vip_on_peer.sh   (exit 0 = pass)
#
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="$DIR/../modules.pre/sdk_pacemaker.sh"

T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
mkdir "$T/bin"

for fn in pacemaker_vip_on_peer pacemaker_node_cleanup; do
    eval "$(awk -v fn="^$fn\\\\(\\\\)" '$0 ~ fn {f=1} f{print} f&&/^}/{exit}' "$SRC" | sed "s#/usr/sbin/#$T/bin/#g")"
    [ "$(type -t $fn)" = function ] || { echo "FAIL: $fn not extracted from $SRC"; exit 1; }
done

cat > "$T/bin/crm_resource" <<STUB
#!/bin/bash
[ "\$*" = "--locate --resource vip" ] || { echo "unexpected: \$*" >&2; exit 64; }
[ -f $T/hang ] && exec sleep 30
cat $T/out
[ -f $T/err ] && cat $T/err >&2
exit \$(cat $T/rc)
STUB
cat > "$T/bin/pcs" <<STUB
#!/bin/bash
echo "\$*" >> $T/pcs
STUB
chmod +x "$T"/bin/*

Quiet() { [ "$1" = "-n" ] && shift; "$@" >/dev/null 2>&1; }
SRVSTO=2

pass=0 fail=0
ck() { [ "$1" = "$2" ] && pass=$((pass+1)) || { fail=$((fail+1)); echo "FAIL: $3 -> got '$1' want '$2'"; }; }
# on_peer <this node> <stdout> [rc] [stderr]: yes / no
on_peer() {
    HOSTNAME=$1
    printf '%s' "${2:+$2$'\n'}" > "$T/out"
    echo "${3:-0}" > "$T/rc"
    rm -f "$T/err"; [ -z "${4:-}" ] || echo "$4" > "$T/err"
    pacemaker_vip_on_peer >"$T/said" 2>&1 && echo yes || echo no
}

ck "$(on_peer c1 'resource vip is running on: c3')" yes "vip on a peer"
ck "$(cat "$T/said")" "" "nothing printed"
ck "$(on_peer c3 'resource vip is running on: c3')" no "vip on this node"
ck "$(on_peer c1 'resource vip is running on: c10')" yes "a peer whose name starts with this one's"
ck "$(on_peer c10 'resource vip is running on: c1')" yes "a peer whose name this one's starts with"
ck "$(on_peer c1 'resource vip is running on: c3 ')" yes "trailing blank"
ck "$(on_peer c1 'resource vip is NOT running')" no "vip stopped"
ck "$(on_peer c1 $'resource vip is running on: c3\nresource vip is running on: c1')" no "vip on a peer and on this node"
ck "$(on_peer c1 '' 105 'crm_resource: Could not connect to the CIB: No such device or address')" no "pacemaker not running"
ck "$(on_peer c1 '' 105 "crm_resource: Resource 'vip' not found")" no "no vip resource yet"

touch "$T/hang"
start=$SECONDS
ck "$(on_peer c1 'resource vip is running on: c3')" no "pacemaker does not answer"
[ $((SECONDS - start)) -lt 10 ]; ck $? 0 "the query is bounded"
rm -f "$T/hang"

HOSTNAME=c1 pacemaker_node_cleanup
ck "$(cat "$T/pcs")" "resource cleanup node=c1" "cleanup is limited to this node"

echo "----"; echo "PASS=$pass FAIL=$fail"
[ "$fail" -eq 0 ]
