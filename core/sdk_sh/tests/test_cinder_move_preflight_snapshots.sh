#!/bin/bash
#
# _pf_snapshots: the volume move preflight must see the snapshots of a volume
# in any project, not only admin's own (#2322).
#
#   Run: bash test_cinder_move_preflight_snapshots.sh
#
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
SRC=$(dirname "${BASH_SOURCE[0]}")/../modules/sdk_cinder.sh
sed -n '/^_pf_snapshots()/p' $SRC > $T/fn.sh            # one-liner
source $T/fn.sh
pass=0 fail=0
chk(){ # description actual expected
    if [ "$2" = "$3" ] ; then
        pass=$((pass+1)); printf 'PASS %-46s -> %s\n' "$1" "$2"
    else
        fail=$((fail+1)); printf 'FAIL %-46s -> got "%s", want "%s"\n' "$1" "$2" "$3"
    fi
}

# The client as admin: a snapshot of a tenant volume is listed only with
# --all-projects; without it the list is empty.
fake_openstack() {
    echo "$*" > $T/args
    case " $* " in
        *" --all-projects "*) echo "snap-tenant-1" ;;
    esac
}
# shellcheck disable=SC2034  # read by the sourced function
OPENSTACK=fake_openstack

chk "tenant volume snapshot is seen"  "$(_pf_snapshots vol-tenant)" "snap-tenant-1"
chk "asks for the given volume"       "$(grep -o -- '--volume [^ ]*' $T/args)" "--volume vol-tenant"

echo "pass=$pass fail=$fail"
[ $fail -eq 0 ]
