#!/bin/bash
#
# os_nova_compute_id_restore: a reinstalled node comes back without /var/lib/nova/compute_id
# while nova still has its compute node, and nova-compute refuses to start. Before it starts,
# the node's own compute node UUID is written back, only when exactly one hypervisor has this
# hostname and its service host is this host (#2356).
#
# The openstack stub answers as openstack client 9.0.1 did against nova on a 1cc
# (CUBE_3.3.0_20261224-0857, compute service up and down; execution-log.md, 2026-12-30).
#
#   Run: bash test_os_nova_compute_id_restore.sh
#
set -u
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
SRC=$(dirname "${BASH_SOURCE[0]}")/../modules/sdk_os.sh
b="$(sed -n '/^os_nova_compute_id_restore()/,/^}/p' $SRC | sed -e "s#/var/lib/nova/#$T/#g")"
[ -n "$b" ] || { echo "FAIL: os_nova_compute_id_restore not extracted"; exit 1; }
eval "$b"
pass=0 fail=0
chk(){ # description actual expected
    if [ "$2" = "$3" ] ; then
        pass=$((pass+1)); printf 'PASS %-52s -> %s\n' "$1" "$2"
    else
        fail=$((fail+1)); printf 'FAIL %-52s -> got "%s", want "%s"\n' "$1" "$2" "$3"
    fi
}

ID=5ee1bc71-af73-4aba-8ce4-34383267bfd0
HOSTNAME=cc1
# su: record the call, then run the command as this user; with SU_FAIL, leave the temp file
# behind and fail, as when the write or the rename fails
SU_FAIL=
su() { echo "$*" >> $T/su; [ -z "$SU_FAIL" ] || { : > $T/compute_id.new; return 1; }; sh -c "$4"; }
# openstack: "list" answers from $T/list (or fails when $T/list is missing), "show" with $T/show
fake_openstack() {
    echo "$*" >> $T/calls
    case "$*" in
        *"hypervisor list -f json") [ -f $T/list ] && cat $T/list ;;
        *"hypervisor show "*" -f value -c service_host") [ -f $T/show ] && cat $T/show ;;
        *) return 1 ;;
    esac
}
OPENSTACK=fake_openstack

hv() { # hostname id
    printf '{"ID": "%s", "Hypervisor Hostname": "%s", "Hypervisor Type": "QEMU", "Host IP": "10.1.0.1", "State": "down"}' $2 $1
}
setup() { # list-json show-output
    rm -f $T/compute_id $T/compute_id.new $T/list $T/show $T/calls $T/su
    [ -n "$1" ] && echo "$1" > $T/list
    [ -n "$2" ] && echo "$2" > $T/show
}
run() { umask 077; os_nova_compute_id_restore >/dev/null 2>&1; echo $?; }
content() { [ -e $T/compute_id ] && cat $T/compute_id || echo "<none>"; }

# 1. the file is there: nothing is asked or written
setup "[$(hv cc1 $ID)]" cc1
printf '%s' other-id > $T/compute_id
chk "existing file: returns 0"                     "$(run)" 0
chk "existing file: left as it was"                "$(content)" other-id
chk "existing file: no API call"                   "$( [ -e $T/calls ] && wc -l < $T/calls | tr -d ' ' || echo 0)" 0

# 2. one hypervisor with this hostname and service host: its UUID is written
setup "[$(hv cc1 $ID), $(hv cc2 1d5c2e0a-1111-2222-3333-444455556666)]" cc1
chk "single match: returns 0"                      "$(run)" 0
chk "single match: UUID written"                   "$(content)" $ID
chk "single match: no trailing newline"            "$(wc -c < $T/compute_id | tr -d ' ')" 36
chk "single match: written as nova"                "$(awk '{print $NF}' $T/su)" nova
chk "single match: mode 0644"                      "$(stat -c %a $T/compute_id 2>/dev/null || stat -f %Lp $T/compute_id)" 644
chk "single match: microversion 2.88 on both calls" "$(grep -c -- '--os-compute-api-version 2.88' $T/calls)" 2
chk "single match: no temp file left"              "$( [ -e $T/compute_id.new ] && echo left || echo gone)" gone

# 2b. the write fails: nothing written, the temp file removed
setup "[$(hv cc1 $ID)]" cc1
SU_FAIL=1
chk "write fails: returns 0, not written"          "$(run)$(content)" "0<none>"
chk "write fails: temp file removed"               "$( [ -e $T/compute_id.new ] && echo left || echo gone)" gone
SU_FAIL=

# 3. only a longer name starting with this hostname: no match (show answers cc1, so only the
#    name match can stop it)
setup "[$(hv cc10 $ID)]" cc1
chk "prefix of another hostname: returns 0"        "$(run)" 0
chk "prefix of another hostname: not written"      "$(content)" "<none>"

# 4. two hypervisors with this hostname: ambiguous
setup "[$(hv cc1 $ID), $(hv cc1 1d5c2e0a-1111-2222-3333-444455556666)]" cc1
chk "two matches: not written"                     "$(run)$(content)" "0<none>"

# 5. the API does not answer
setup "" ""
chk "API fails: not written"                       "$(run)$(content)" "0<none>"

# 6. no hypervisor at all (first start of a new node)
setup "[]" ""
chk "no hypervisor: not written"                   "$(run)$(content)" "0<none>"

# 7. the hypervisor name matches but its service belongs to another host
setup "[$(hv cc1 $ID)]" cc9
chk "service host differs: not written"            "$(run)$(content)" "0<none>"

# 8. show fails (as below 2.88 while the compute service is down)
setup "[$(hv cc1 $ID)]" ""
chk "show fails: not written"                      "$(run)$(content)" "0<none>"

# 9. an ID that is not a UUID (a pre-2.53 integer id)
setup '[{"ID": 7, "Hypervisor Hostname": "cc1"}]' cc1
chk "non-UUID id: not written"                     "$(run)$(content)" "0<none>"

echo "pass=$pass fail=$fail"
[ $fail -eq 0 ]
