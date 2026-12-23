#!/bin/bash
#
# os_octavia_amp_image_release_check: compare the newest amphora image's release
# with the controller's, reading the property os_image_import writes
# (os_version) and the one older imports wrote (os_vers), and report an image
# with neither (#2166).
#
#   Run: bash test_os_octavia_amp_image_release_check.sh
#
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
SRC=$(dirname "${BASH_SOURCE[0]}")/../modules/sdk_os.sh
sed -n '/^os_octavia_amp_image_release_check()/,/^}/p' $SRC > $T/fn.sh
source $T/fn.sh
pass=0 fail=0
chk(){ # description actual expected
    if [ "$2" = "$3" ] ; then
        pass=$((pass+1)); printf 'PASS %-46s -> %s\n' "$1" "$2"
    else
        fail=$((fail+1)); printf 'FAIL %-46s -> got "%s", want "%s"\n' "$1" "$2" "$3"
    fi
}

# controller runs from the gazpacho venv
readlink() { echo /opt/openstack-gazpacho/bin/octavia-worker; }
# newest amphora-tagged image and its properties
fake_openstack() {
    case "$*" in
        "image list"*) echo img-1 ;;
        "image show"*) cat $T/props ;;
    esac
}
# shellcheck disable=SC2034  # read by the sourced function
OPENSTACK=fake_openstack

echo '{"properties":{"os_version":"gazpacho"}}' > $T/props
chk "os_version same release: silent"   "$(os_octavia_amp_image_release_check)" ""

echo '{"properties":{"os_version":"yoga"}}' > $T/props
chk "os_version other release: flagged" "$(os_octavia_amp_image_release_check | grep -c 'amphora image is yoga')" "1"

echo '{"properties":{"os_vers":"amphora-x64-haproxy-yoga"}}' > $T/props
chk "old os_vers other release: flagged" "$(os_octavia_amp_image_release_check | grep -c 'amphora image is amphora-x64-haproxy-yoga')" "1"

echo '{"properties":{"os_vers":"amphora-x64-haproxy-gazpacho"}}' > $T/props
chk "old os_vers same release: silent"  "$(os_octavia_amp_image_release_check)" ""

echo '{"properties":{"os_distro":"linux"}}' > $T/props
chk "no release property: reported"     "$(os_octavia_amp_image_release_check | grep -c 'amphora image release is unknown')" "1"

: > $T/props
chk "image show fails: silent"          "$(os_octavia_amp_image_release_check)" ""

echo "pass=$pass fail=$fail"
[ $fail -eq 0 ]
