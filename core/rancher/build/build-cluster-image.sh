#!/bin/bash
#
# Build the VM image App Framework boots its RKE2 nodes from: the Ubuntu cloud image, the
# packages a node needs, and the container images of one RKE2 release, so that a cluster comes
# up on a site without internet access. The RKE2 release itself is not in it: Rancher's
# system-agent installs it from rancher/system-agent-installer-rke2.
#
# Usage: build-cluster-image.sh <rke2 version> <ubuntu serial> <ubuntu sha256> <output .raw>
#   <ubuntu serial> and its sha256 name one release of the cloud image, for example 20261212
#   (https://cloud-images.ubuntu.com/releases/26.04/). Needs guestfish, qemu-img and /dev/kvm.
#
set -euo pipefail

RKE2_VERSION=$1
UBUNTU_SERIAL=$2
UBUNTU_SHA256=$3
OUT=$4

DISK_SIZE=10G
UBUNTU_REL=26.04
UBUNTU_IMG=ubuntu-${UBUNTU_REL}-server-cloudimg-amd64.img
UBUNTU_URL=https://cloud-images.ubuntu.com/releases/${UBUNTU_REL}/release-${UBUNTU_SERIAL}/${UBUNTU_IMG}
RKE2_URL=https://github.com/rancher/rke2/releases/download/${RKE2_VERSION/+/%2B}
# core has Kubernetes, etcd, CoreDNS, Traefik and the rest every node runs; cilium is the CNI
# appctl picks. rke2-images.linux-amd64 would repeat core and add canal, which nothing uses.
RKE2_IMAGES="rke2-images-core.linux-amd64.tar.zst rke2-images-cilium.linux-amd64.tar.zst"
# The guest agent reports the VM's addresses and disk use to nova; the other two mount
# Manila shares.
PACKAGES="qemu-guest-agent nfs-common cifs-utils"

export LIBGUESTFS_BACKEND=direct
WORK=$(mktemp -d "$(dirname "$OUT")/cluster-image.XXXXXX")
trap 'rm -rf "$WORK"' EXIT

get() { curl -fsSL --retry 3 -o "$WORK/$2" "$1/$2" ; }

echo "[Download]"
pids=
get "${UBUNTU_URL%/*}" "$UBUNTU_IMG" & pids+=" $!"
for f in sha256sum-amd64.txt $RKE2_IMAGES ; do get "$RKE2_URL" "$f" & pids+=" $!" ; done
for p in $pids ; do wait "$p" ; done

echo "[Verify]"
( cd "$WORK"
  echo "$UBUNTU_SHA256  $UBUNTU_IMG" | sha256sum -c -
  for f in $RKE2_IMAGES ; do grep -E " \*?$f\$" sha256sum-amd64.txt | sha256sum -c - ; done )

echo "[Resize]"
# The cloud image leaves no room for the RKE2 images. Its root is partition 1, the last one on
# the disk; cloud-init grows it again to the size of the VM's own disk. The filesystem is grown
# while mounted, with the image's own resize2fs: the build host's e2fsprogs can be too old for it.
qemu-img resize -q -f qcow2 "$WORK/$UBUNTU_IMG" "$DISK_SIZE"
guestfish --rw --format=qcow2 -a "$WORK/$UBUNTU_IMG" <<EOF
run
part-expand-gpt /dev/sda
part-resize /dev/sda 1 -34
EOF

echo "[Customize]"
# 20-apparmor.conf is the override Ubuntu's own 10-apparmor.conf points to. RKE2 v1.37.3 has
# containerd 2.3.7 (rancher/rke2#12135); drop it once RKE2_VERSION brings 2.3.8 or later.
# policy-rc.d keeps apt from starting services inside the image. machine-id is emptied, not
# removed: systemd then makes a new one at the first boot of each VM.
guestfish --rw --network --format=qcow2 -a "$WORK/$UBUNTU_IMG" -i <<EOF
sh "resize2fs /dev/sda1"
write /usr/sbin/policy-rc.d "#!/bin/sh\nexit 101\n"
chmod 0755 /usr/sbin/policy-rc.d
sh "apt-get -q update"
sh "DEBIAN_FRONTEND=noninteractive apt-get -q -y --no-install-recommends install $PACKAGES"
sh "apt-get clean && rm -rf /var/lib/apt/lists/* && rm -f /usr/sbin/policy-rc.d"
mkdir-p /var/lib/rancher/rke2/agent/images
$(for f in $RKE2_IMAGES ; do echo "upload $WORK/$f /var/lib/rancher/rke2/agent/images/$f" ; done)
write /etc/sysctl.d/20-apparmor.conf "# containerd before 2.3.8 denies containers signals to their own processes with this on\nkernel.apparmor_restrict_unprivileged_unconfined = 0\n"
write /etc/cube-cluster-image "ubuntu ${UBUNTU_REL} ${UBUNTU_SERIAL}\nrke2 ${RKE2_VERSION}\n"
truncate /etc/machine-id
rm-f /var/lib/dbus/machine-id
sh "rm -f /etc/ssh/ssh_host_* /var/log/apt/* /var/log/dpkg.log"
fstrim /
EOF

echo "[Convert]"
qemu-img convert -O raw "$WORK/$UBUNTU_IMG" "$OUT.tmp"
mv -f "$OUT.tmp" "$OUT"
# The bare hash: core/extpacks/Makefile compares this file byte for byte
md5sum "$OUT" | awk '{print $1}' > "$OUT.md5"
qemu-img info "$OUT"
