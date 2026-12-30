#!/bin/bash
#
# Test for _health_nova_auto_repair() (#1301): no nova-compute is restarted while nova
# records a migrating VM, or cannot say; it could start a second copy of the VM.
#
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="${SDK_HEALTH_SH:-$DIR/../modules/sdk_health.sh}"
T=$(mktemp -d) ; trap 'rm -rf "$T"' EXIT
eval "$(sed -n '/^_health_nova_auto_repair()/,/^}/p' "$SRC" | sed "s|/var/log/|$T/|")"

fail=0
chk(){ [ "$2" = "$3" ] && echo "  ok  $1" || { fail=1; echo "FAIL: $1: got [$2] want [$3]"; } ; }
remote_systemd_restart(){ RESTARTED+="$1:$2 " ; }
OPENSTACK=os
os(){ [ "$MOVING" != error ] || return 1 ; [ -z "$MOVING" ] || echo "$MOVING" ; }
repair(){ MOVING=$1 RESTARTED="" ; _health_nova_auto_repair ; }

ERR_CODE=5
ERR_MSG="nova-conductor n1 enabled down\nnova-compute n2 enabled down\nnova-compute n3 enabled up\n"
repair ""    ; chk "nothing migrating: both restarted" "$RESTARTED" "n2:openstack-nova-compute n1:openstack-nova-conductor "
repair vm-1  ; chk "migrating VM: nova-compute held" "$RESTARTED" "n1:openstack-nova-conductor "
chk "the reason is logged" "$(cat "$T/health_nova_error.log")" "nova-compute on n2 not restarted: migrating VMs: vm-1"
repair error ; chk "nova does not answer: held" "$RESTARTED" "n1:openstack-nova-conductor "
exit $fail
