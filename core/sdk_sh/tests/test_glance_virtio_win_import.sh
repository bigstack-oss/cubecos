#!/bin/bash
#
# Unit test for glance_virtio_win_import in ../modules/sdk_glance.sh (#2294).
# It must make the virtio-win ISO outside /usr/share/virtio-win without *.pdb, upload
# it public with the virtio-win tag once per release, delete this project's other
# tagged public images only once that is done, leave other projects' images alone, and
# clean up its temporary directory whatever fails.
# Self-contained: extract the function and stub rpm, openstack and xorrisofs, in the
# output formats they have on a CubeCOS node.
#   Run: bash test_glance_virtio_win_import.sh (exit 0 = pass)
#   Negative control (must FAIL):
#     git show origin/develop:core/sdk_sh/modules/sdk_glance.sh > /tmp/old.sh
#     SRC=/tmp/old.sh bash test_glance_virtio_win_import.sh
#
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="${SRC:-$DIR/../modules/sdk_glance.sh}"

fn="$(awk '$0 == "glance_virtio_win_import()" {f=1} f{print} f&&/^}/{exit}' "$SRC")"
[ -n "$fn" ] || { echo "FAIL: glance_virtio_win_import not found in $SRC"; exit 1; }
eval "$fn"

pass=0 fail=0
check() {
    if [ "$2" = "$3" ]; then
        pass=$((pass+1))
    else
        fail=$((fail+1))
        echo "FAIL: $1: got '$2', want '$3'"
    fi
}
calls() { grep -c -- "$1" "$CALLS"; }

TMP=$(mktemp -d) || exit 1
trap 'rm -rf "$TMP"' EXIT
export CALLS=$TMP/calls
export VIRTIO_WIN=$TMP/virtio-win
mkdir -p "$VIRTIO_WIN/drivers/by-driver" "$VIRTIO_WIN/drivers/by-os"

# not installed: rc 1 and the message on stdout (1cc, rpm -q --qf "%{VERSION}" no-such-pkg)
rpm() {
    echo "rpm $*" >> "$CALLS"
    [ -n "$RPM_VER" ] || { echo "package virtio-win is not installed"; return 1; }
    printf '%s' "$RPM_VER"
}
openstack() {
    echo "openstack $*" >> "$CALLS"
    case "$1 $2" in
        "token issue") echo padmin ;;
        "image list") [ "$LIST_RC" = 0 ] && printf '%b' "$IMAGES"; return "$LIST_RC" ;;
        "image create") return "$CREATE_RC" ;;
    esac
    return 0
}
OPENSTACK=openstack
xorrisofs() {
    echo "xorrisofs $*" >> "$CALLS"
    local o=
    while [ $# -gt 0 ]; do [ "$1" = -o ] && o=$2; shift; done
    echo "$o" > "$TMP/iso_path"
    [ "$XORRISO_RC" = 0 ] && touch "$o"
    return "$XORRISO_RC"
}

run() {
    : > "$CALLS"
    rm -f "$TMP/iso_path"
    glance_virtio_win_import > "$TMP/output" 2>&1
    RC=$?
}
iso_dir() { dirname "$(cat "$TMP/iso_path")"; }

# No virtio-win installed: nothing to do, even with the directory there.
RPM_VER='' IMAGES='' LIST_RC=0 CREATE_RC=0 XORRISO_RC=0
run
check 'no rpm rc' "$RC" 0
check 'no rpm: no glance call' "$(calls openstack)" 0

# This release is already in glance: nothing made, nothing deleted.
RPM_VER=0.1.302 IMAGES='2e319bf1 virtio-win-0.1.302 active padmin\n'
run
check 'present rc' "$RC" 0
check 'present: no ISO made' "$(calls xorrisofs)" 0
check 'present: no delete' "$(calls 'image delete')" 0

# An older release and an upload that did not finish: both deleted, then a new one.
# Another project's image with the tag is left alone.
IMAGES='old1 virtio-win-0.1.285 active padmin\nq1 virtio-win-0.1.302 queued padmin\n'
IMAGES+='u1 virtio-win-0.1.285 active puser\n'
run
check 'upgrade rc' "$RC" 0
check 'upgrade: old release deleted' "$(calls 'image delete old1')" 1
check 'upgrade: unfinished upload deleted' "$(calls 'image delete q1')" 1
check "upgrade: another project's image kept" "$(calls 'image delete u1')" 0
check 'only public images listed' "$(calls 'image list --public --tag virtio-win')" 1
check 'ISO written under /var/tmp' "$(iso_dir | grep -c '^/var/tmp/virtio-win\.')" 1
check 'debug symbols left out' "$(calls "-m \*.pdb")" 1
check 'volume label is plain virtio-win' "$(calls '-V virtio-win ')" 1
check 'uploaded public, iso, tagged' "$(calls 'image create --public --disk-format iso --container-format bare --tag virtio-win --file .*virtio-win-0.1.302.iso virtio-win-0.1.302')" 1
check 'temporary directory removed' "$([ -e "$(iso_dir)" ] && echo left || echo gone)" gone
check 'old release deleted after the upload' \
    "$(grep -n -e 'image create' -e 'image delete old1' "$CALLS" | head -1 | grep -c 'image create')" 1

# glance cannot list images: nothing made.
IMAGES='' LIST_RC=1
run
check 'list failure rc' "$RC" 1
check 'list failure: no ISO made' "$(calls xorrisofs)" 0
LIST_RC=0

# The ISO cannot be made: no upload, nothing left behind.
XORRISO_RC=1
run
check 'xorrisofs failure rc' "$RC" 1
check 'xorrisofs failure: no upload' "$(calls 'image create')" 0
check 'xorrisofs failure: temporary directory removed' "$([ -e "$(iso_dir)" ] && echo left || echo gone)" gone
XORRISO_RC=0

# The upload fails: reported, nothing left behind, the older release kept.
CREATE_RC=1 IMAGES='old1 virtio-win-0.1.285 active padmin\n'
run
check 'upload failure rc' "$RC" 1
check 'upload failure: temporary directory removed' "$([ -e "$(iso_dir)" ] && echo left || echo gone)" gone
check 'upload failure: older release kept' "$(calls 'image delete')" 0

if [ "$fail" = 0 ]; then
    echo "PASS ($pass checks)"
    exit 0
fi
echo "FAIL ($fail failures, $pass checks passed)"
exit 1
