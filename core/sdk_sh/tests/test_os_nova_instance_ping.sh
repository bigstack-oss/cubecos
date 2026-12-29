#!/bin/bash
#
# Unit test for os_nova_instance_ping() and _os_mgr_ping_host() in ../modules/sdk_os.sh,
# covering #482: the probe reported VMs that are not down as unreachable (resp -1), and
# reported the VMs of a powered-off compute as reachable (OVN answers ARP for their ports).
#
# Self-contained: extracts the functions and stubs mariadb (neutron ports, nova
# instances), ssh (the namespace check and arping on the compute), ping, cubectl and pcs,
# so it needs no cluster.
#
#   Run: bash test_os_nova_instance_ping.sh   (exit 0 = pass)
#
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="$DIR/../modules/sdk_os.sh"

extract() { awk -v fn="^$1\\\\(\\\\)" '$0 ~ fn {f=1} f{print} f&&/^}/{exit}' "$2"; }
load() { # load <file>
    local fn
    unset -f _os_instance_ping_close
    for fn in _os_mgr_ping_host _os_instance_ping_close os_nova_instance_ping ; do
        # the negative control's module has no _os_instance_ping_close
        [ "$1" = "$SRC" ] || [ "$fn" != _os_instance_ping_close ] || continue
        eval "$(extract "$fn" "$1")"
        [ "$(type -t "$fn")" = function ] || { echo "FAIL: $fn not extracted from $1"; exit 1; }
    done
}
load "$SRC"

command -v jq >/dev/null 2>&1 || { echo "SKIP: needs jq"; exit 0; }

HOSTNAME=cc1
FORMAT=line
HEX_SDK=hex_sdk
INSTANCE_PING_STATE=$(mktemp)
trap 'rm -f "$INSTANCE_PING_STATE"' EXIT
is_control_node() { return 0; }
pcs() { :; }                       # non-HA: no IPaddr2 resource
hostname() { echo cc1; }
os_mgr_port_reap() { :; }
cubectl() { echo "$COMPUTES"; }

# hosts that do not answer ping
DOWN=" "
ping() { local h=${@: -1}; case "$DOWN" in *" $h "*) return 1 ;; esac; return 0; }

# neutron: port network_id device_id ip project; nova: uuid host. NOVA_NOW, when set, is
# what nova holds once a probe has had no reply (the VM may have gone since the pass began)
NEUTRON_PORTS=
NOVA_ACTIVE=
unset NOVA_NOW
mariadb() {
    local a="$*" u
    case "$a" in
        *"-D nova"*"COUNT(*)"*)   # NOVA_FAIL: nova's database does not answer
            [ -z "${NOVA_FAIL:-}" ] || return 1
            u=${a#*uuid = \'} ; u=${u%%\'*}
            printf '%s\n' "${NOVA_VMSTATE_ACTIVE-$NOVA_ACTIVE}" | grep -c "^$u"$'\t' ;;
        *"-D nova"*"uuid = '"*)
            u=${a#*uuid = \'} ; u=${u%%\'*}
            printf '%s\n' "${NOVA_NOW-$NOVA_ACTIVE}" | grep -q "^$u"$'\t' && echo 1 ;;
        *"-D neutron"*"FROM ports"*) printf 'id\tnetwork_id\tdevice_id\tip_address\tproject_id\n%s\n' "$NEUTRON_PORTS" ;;
        *"-D neutron"*"FROM networks"*) printf 'name\nprivate\n' ;;
        *"-D neutron"*"FROM subnets"*) printf 'cidr\n10.0.0.0/24\n' ;;
        *"-D nova"*) [ -n "$NOVA_ACTIVE" ] && printf '%s\n' "$NOVA_ACTIVE" ;;
    esac
}

# on the compute: the namespace, and arping. NO_NETNS: no mgr namespace; REPLY: IPs that
# answer; SSH_FAIL: IPs whose ssh fails
NO_NETNS=0
REPLY=" "
SSH_FAIL=" "
ssh() {
    shift   # the compute
    case "$1" in
        test) [ "$NO_NETNS" = 1 ] && return 1; return 0 ;;
        hex_sdk) return 0 ;;
    esac
    local ip=${@: -1}
    case "$SSH_FAIL" in *" $ip "*) return 255 ;; esac
    case "$REPLY" in *" $ip "*) echo "Unicast reply from $ip [FA:16:3E:00:00:01]  0.812ms"; return 0 ;; esac
    echo "Sent 3 probes (3 broadcast(s))"; return 1
}

pass=0 fail=0
ck() { [ "$1" = "$2" ] && pass=$((pass+1)) || { fail=$((fail+1)); echo "FAIL: $3 -> got '$1' want '$2'"; }; }
point() { echo "$OUT" | grep "id=$1," | sed 's/.* resp=//'; }

NET=11111111-aaaa-bbbb-cccc-000000000001
COMPUTES='[{"hostname":"cmp1"},{"hostname":"cmp2"}]'
NEUTRON_PORTS=$(printf 'p1\t%s\tvm1\t10.0.0.5\tproj\np2\t%s\tvm2\t10.0.0.6\tproj\np3\t%s\tvm3\t10.0.0.7\tproj\np4\t%s\tvm4\t10.0.0.8\tproj\np5\t%s\tvm5\t10.0.0.9\tproj' $NET $NET $NET $NET $NET)
# vm4 is not ACTIVE (stopped, deleted, migrating): nova does not list it
NOVA_ACTIVE=$(printf 'vm1\tcmp1\nvm2\tcmp1\nvm3\tcmp2\nvm5\tcmp1')

# ---- 1. reachable, unreachable, and not probed ----
REPLY=" 10.0.0.5 10.0.0.7 " SSH_FAIL=" 10.0.0.9 "
OUT=$(os_nova_instance_ping arping 2>/dev/null)
ck "$(point vm1)" 0.812 "reply: its time"
ck "$(point vm2)" -1 "no reply to 3 tries: -1"
ck "$(point vm3)" 0.812 "on the other compute: its time"
ck "$(point vm4)" "" "not ACTIVE: no point"
ck "$(point vm5)" "" "ssh failed: no point"
ck "$(echo "$OUT" | grep -c '^vm.health,host=cc1,proto=arping,id=vm1,ip=10.0.0.5 resp=')" 1 "line format unchanged"

# ---- 1b. deleted or stopped after the pass read nova: no point, not a -1 that telegraf
# would serve for 35 minutes ----
NOVA_NOW=$(printf 'vm1\tcmp1\nvm3\tcmp2\nvm5\tcmp1')
OUT=$(os_nova_instance_ping arping 2>/dev/null)
ck "$(point vm2)" "" "gone since the pass began: no point"
ck "$(point vm1)" 0.812 "still running: its time"
unset NOVA_NOW

# ---- 1c. reported by one pass, gone by the next: -3 once, in place of the point telegraf would
# serve for 35 minutes ----
OUT=$(os_nova_instance_ping arping 2>/dev/null)
ck "$(point vm2)" -1 "down, before it goes"
NOVA_KEEP=$NOVA_ACTIVE NOVA_ACTIVE=$(printf 'vm1\tcmp1\nvm3\tcmp2\nvm5\tcmp1')
OUT=$(NOVA_FAIL=1 os_nova_instance_ping arping 2>/dev/null)
ck "$(point vm2)" "" "nova's database does not answer: nothing known, no point"
OUT=$(NOVA_VMSTATE_ACTIVE=$NOVA_KEEP os_nova_instance_ping arping 2>/dev/null)
ck "$(point vm2)" "" "still active with a task, an evacuation: no point"
OUT=$(os_nova_instance_ping arping 2>/dev/null)
ck "$(point vm2)" -3 "deleted or stopped: -3"
ck "$(point vm1)" 0.812 "still running: its time only"
OUT=$(os_nova_instance_ping arping 2>/dev/null)
ck "$(point vm2)" "" "once"
NOVA_ACTIVE=$NOVA_KEEP

# ---- 2. a compute that does not answer ping: its VMs -2, whatever ARP says ----
DOWN=" cmp2 " REPLY=" 10.0.0.5 10.0.0.7 " SSH_FAIL=" "
OUT=$(os_nova_instance_ping arping 2>/dev/null)
ck "$(point vm3)" -2 "compute down: -2 although OVN answers ARP"
ck "$(point vm1)" 0.812 "other compute unaffected"

# ---- 3. no compute answers: no probe at all, rather than every VM -1 ----
DOWN=" cmp1 cmp2 "
OUT=$(os_nova_instance_ping arping 2>/dev/null)
ck "$OUT" "" "no reachable compute: no points"

# ---- 4. no mgr namespace on the compute: nothing known about that network's VMs ----
DOWN=" " NO_NETNS=1
OUT=$(os_nova_instance_ping arping 2>/dev/null)
ck "$OUT" "" "no namespace: no points"
NO_NETNS=0

# ---- 5. off the VIP holder: nothing ----
pcs() { echo " * vip (ocf:heartbeat:IPaddr2): Started cc2"; }
OUT=$(os_nova_instance_ping arping 2>/dev/null)
ck "$(echo "$OUT" | grep -c ' resp=-3$')/$(echo "$OUT" | wc -l)" 4/4 "the VIP moved away: -3 for all it reported, and no other point"
OUT=$(os_nova_instance_ping arping 2>/dev/null)
ck "$OUT" "" "not the VIP holder: no points"

# ---- 6. negative control: the probe before #482 reports both kinds wrongly ----
pcs() { :; }
BASE_REF=83c5688a
BASE_SRC=$(mktemp)
trap 'rm -f "$BASE_SRC" "$INSTANCE_PING_STATE"' EXIT
if git -C "$DIR" show "$BASE_REF:core/sdk_sh/modules/sdk_os.sh" > "$BASE_SRC" 2>/dev/null; then
    load "$BASE_SRC"
    DOWN=" cmp2 " REPLY=" 10.0.0.5 10.0.0.7 " SSH_FAIL=" "
    OUT=$(os_nova_instance_ping arping 2>/dev/null)
    ck "$(point vm4)" -1 "negative control: a VM nova does not run is reported unreachable"
    ck "$(point vm3)" 0.812 "negative control: a VM of a dead compute is reported reachable"
else
    echo "SKIP: negative control needs git object $BASE_REF"
fi

echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
