#!/bin/sh
#
# Refuse a firmware update whose k3s cannot take the running k3s servers to its own release.
#
#   upgrade-precheck.sh <k3s directory of the image being staged>
#
# k3s upgrades one minor version at a time, and an image carries its own release as <dir>/k3s and
# the releases below it as <dir>/ladder/<version>/k3s. It can therefore take a server from one minor
# below the lowest of them up to its own release, and from nowhere else: a server below that would
# skip a minor at its migration boot, and one above it would go down a minor.
#
# core/main/update.sh runs this on each k3s server while the package stages, on the firmware being
# replaced and before anything else, and a failed stage makes a rolling update reboot no node. An
# HA cluster can run an older k3s than its firmware ships: 3.2.0 steps k3s up at the end of its roll
# and does not report a step that fails.
#
# Exits 1, printing why, when the update must not go ahead.
set -u
dir=$1

minor() { echo "$1" | sed -n 's/^v1\.\([0-9][0-9]*\)\..*/\1/p' ; }

final=$("$dir/k3s" --version 2>/dev/null | awk 'NR == 1 {print $3}')
hi=$(minor "$final")
[ -n "$hi" ] || { echo "k3s: cannot read the version of $dir/k3s" ; exit 1 ; }
lo=$hi
for v in $(ls "$dir/ladder" 2>/dev/null) ; do
    m=$(minor "$v")
    if [ -n "$m" ] && [ "$m" -lt "$lo" ] ; then lo=$m ; fi
done
lo=$((lo - 1))

if ! servers=$(timeout 60 k3s kubectl get nodes -l node-role.kubernetes.io/control-plane \
        -o jsonpath='{range .items[*]}{.metadata.name}{" "}{.status.nodeInfo.kubeletVersion}{"\n"}{end}' 2>&1) \
        || [ -z "$servers" ] ; then
    echo "k3s: cannot list the k3s servers to check that this image can upgrade them: $servers"
    exit 1
fi

below=
above=
while read -r name ver ; do
    [ -n "$name" ] || continue
    m=$(minor "$ver")
    if [ -z "$m" ] || [ "$m" -lt "$lo" ] ; then
        below="$below $name ($ver)"
    elif [ "$m" -gt "$hi" ] ; then
        above="$above $name ($ver)"
    fi
done <<EOF
$servers
EOF

[ -n "$below$above" ] || exit 0
echo "k3s: this image upgrades k3s servers from v1.$lo to $final, one minor version at a time."
[ -z "$below" ] || echo "Older:$below. Finish the k3s upgrade the current firmware started (hex_sdk k3s_upgrade_ladder), then update again."
[ -z "$above" ] || echo "Newer:$above. This image would take them down a minor version."
exit 1
