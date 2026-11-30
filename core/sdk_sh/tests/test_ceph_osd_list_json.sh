#!/bin/bash
#
# ceph_osd_list -f json: one valid JSON array whatever order the OSD ids come
# in. ceph_get_ids_by_dev sorts them as strings, so a disk with osd.7 and
# osd.11 gives "11 7" (#2289).
#
#   Run: bash test_ceph_osd_list_json.sh
#
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
SRC=$(dirname "${BASH_SOURCE[0]}")/../modules/sdk_ceph.sh
sed -n '/^_ceph_osd_list()/,/^}/p' $SRC > $T/fn.sh
sed -n '/^ceph_osd_list()/,/^}/p' $SRC >> $T/fn.sh
source $T/fn.sh
pass=0 fail=0
chk(){ # description actual expected
    if [ "$2" = "$3" ] ; then
        pass=$((pass+1)); printf 'PASS %-46s -> %s\n' "$1" "$2"
    else
        fail=$((fail+1)); printf 'FAIL %-46s -> got "%s", want "%s"\n' "$1" "$2" "$3"
    fi
}

# Hardware and ceph probes of _ceph_osd_list: a healthy, unencrypted disk.
lshw()        { echo '[]'; }
lsblk()       { echo '{"blockdevices":[]}'; }
ceph-volume() { echo '{}'; }
smartctl()    { case " $* " in *" -json "*) echo '{}' ;; *) echo 'SMART overall-health self-assessment test result: PASSED' ;; esac; }
hdsentinel()  { :; }
ceph()        { echo '{}'; }
ceph_get_dev_by_id() { echo -n /dev/sdd; }
fake_hex()    { echo SN123; }
# the device is not an OSD id on this host, so the ids come from the device
fake_ceph()   { printf '7\n11\n'; }
ceph_get_ids_by_dev() { cat $T/ids; }
# shellcheck disable=SC2034  # read by the sourced functions
CEPH=fake_ceph HEX_SDK=fake_hex HOSTNAME=node1

run() { # ids...
    echo -n "$*" > $T/ids
    FORMAT=json ceph_osd_list /dev/sdd
}

chk "ids 11 7: valid JSON"     "$(run 11 7    | jq -c '[.[].osd]' 2>/dev/null)" '["7","11"]'
chk "ids 7 11: valid JSON"     "$(run 7 11    | jq -c '[.[].osd]' 2>/dev/null)" '["7","11"]'
chk "one id: valid JSON"       "$(run 5       | jq -c '[.[].osd]' 2>/dev/null)" '["5"]'
chk "ids 101 12 9: valid JSON" "$(run 101 12 9 | jq -c '[.[].osd]' 2>/dev/null)" '["9","12","101"]'

echo "pass=$pass fail=$fail"
[ $fail -eq 0 ]
