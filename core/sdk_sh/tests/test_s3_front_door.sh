#!/bin/bash
#
# Unit test for ../modules/sdk_s3_front_door.sh.
#
# s3_front_door_up must build the whole front door from the tunings: a tagged OVS internal port
# with a MAC derived from the address, the address, the reply path through the gateway, the
# S3-FRONT-DOOR chain (the S3 port accepted, the rest dropped, first in raw PREROUTING), a TCP-mode haproxy
# that forwards only to the RGW address, optionally over TLS, and one public endpoint of the
# s3-front-door service in the catalogue. A bad setting or a bad certificate must change nothing,
# and a start that fails must take back what was built. s3_front_door_down removes all of it.
#
# Self-contained: every command the module runs is a stub that records its call, and the files it
# writes go to a temp dir, so it needs no node.
#   Run: bash test_s3_front_door.sh   (exit 0 = pass)
#
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="${S3_FRONT_DOOR_SH:-$DIR/../modules/sdk_s3_front_door.sh}"
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

PROG=test
# shellcheck disable=SC1090
source "$SRC"

S3FD_CONF=$T/s3-front-door.cfg
S3FD_PEM=$T/s3-front-door.pem
S3FD_ENDPOINT_STATE=$T/endpoint
S3FD_IPT_STATE=$T/run-iptables
S3FD_IPT_LOCK=$T/lock
OPENSTACK=openstack_stub

pass=0 fail=0
chk() { if [ "$2" = "$3" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $1: got [$2] want [$3]"; fi; }

LOG=$T/calls
ENDPOINTS=$T/endpoints
RESTART_RC=0
KEYSTONE_RC=0

ovs-vsctl() { echo "ovs-vsctl $*" >> "$LOG"; }
ip() { echo "ip $*" >> "$LOG"; [ "$1 $2" = "rule show" ] && return 0; [ "$1 $2" = "rule del" ] && return 1; return 0; }
iptables() { echo "iptables $*" >> "$LOG"; case "$1 $2 $3" in "-t raw -D"|"-t raw -C"|"-t raw -n") return 1 ;; esac; return 0; }
flock() { echo "flock $*" >> "$LOG"; }
iptables-save() { echo "iptables-save" >> "$LOG"; echo saved; }
sysctl() { echo "sysctl $*" >> "$LOG"; }
systemctl() { echo "systemctl $*" >> "$LOG"; [ "$1" = restart ] && return $RESTART_RC; return 0; }
install() { echo "install $*" >> "$LOG"; cp "${@: -2:1}" "${@: -1}"; }
openstack_stub() {
    echo "openstack $*" >> "$LOG"
    case "$1 $2" in
        "service show") [ -f "$T/service" ] ;;
        "service create") touch "$T/service" ;;
        "endpoint list") [ "$KEYSTONE_RC" -eq 0 ] || return 1; cat "$ENDPOINTS" 2>/dev/null ;;
        "endpoint create") echo "id-$(wc -l < "$ENDPOINTS" 2>/dev/null | tr -d ' ') ${@: -1}" >> "$ENDPOINTS" ;;
        "endpoint delete") grep -v "^$3 " "$ENDPOINTS" > "$ENDPOINTS.new"; mv "$ENDPOINTS.new" "$ENDPOINTS" ;;
    esac
}

reset() { : > "$LOG"; : > "$ENDPOINTS"; rm -f "$T/service" "$S3FD_ENDPOINT_STATE" "$S3FD_CONF" "$S3FD_PEM" "$S3FD_IPT_STATE"; RESTART_RC=0; KEYSTONE_RC=0; }
has() { grep -cxF -- "$1" "$LOG"; }
count() { grep -c -- "$1" "$LOG"; }
run() { s3_front_door_up "$@" 2>/dev/null; RC=$?; }

openssl req -x509 -newkey rsa:2048 -nodes -days 30 -subj /CN=front-door -keyout "$T/key.pem" -out "$T/cert.pem" 2>/dev/null
cat "$T/cert.pem" "$T/key.pem" > "$T/good.pem"
openssl req -x509 -newkey rsa:2048 -nodes -days 30 -subj /CN=other -keyout "$T/other.key" -out "$T/other.cert" 2>/dev/null
cat "$T/cert.pem" "$T/other.key" > "$T/mismatch.pem"
cp "$T/cert.pem" "$T/nokey.pem"

# 1. helpers
chk "1 network" "$(_s3fd_network 172.16.50.30/16)" "172.16.0.0/16"
chk "1 network /24" "$(_s3fd_network 10.32.50.77/24)" "10.32.50.0/24"
chk "1 mac" "$(_s3fd_mac 172.16.50.30/16)" "02:fd:ac:10:32:1e"
chk "1 mac leading zero" "$(_s3fd_mac 172.16.08.30/16)" "02:fd:ac:10:08:1e"
chk "1 network leading zero" "$(_s3fd_network 172.16.08.30/16)" "172.16.0.0/16"
chk "1 cidr ok" "$(_s3fd_is_cidr 172.16.50.30/16 && echo y)" "y"
chk "1 cidr no prefix" "$(_s3fd_is_cidr 172.16.50.30 && echo y)" ""
chk "1 cidr bad octet" "$(_s3fd_is_cidr 172.16.50.300/16 && echo y)" ""
chk "1 in network" "$(_s3fd_in_network 172.16.0.254 172.16.50.30/16 && echo y)" "y"
chk "1 outside network" "$(_s3fd_in_network 172.17.0.254 172.16.50.30/16 && echo y)" ""
chk "1 cidr bad prefix" "$(_s3fd_is_cidr 172.16.50.30/33 && echo y)" ""

# 2. plain HTTP, tagged, with a gateway
reset
run 172.16.50.30/16 90 172.16.0.254 "" 10.32.50.10 RegionOne
chk "2 rc" "$RC" 0
chk "2 port" "$(has 'ovs-vsctl --timeout=10 --may-exist add-port provider s3fd0 tag=90 -- set interface s3fd0 type=internal')" 1
chk "2 mac" "$(has 'ip link set s3fd0 address 02:fd:ac:10:32:1e')" 1
chk "2 addr" "$(has 'ip addr add 172.16.50.30/16 dev s3fd0')" 1
chk "2 rp_filter" "$(has 'sysctl -q -w net.ipv4.conf.s3fd0.rp_filter=2')" 1
chk "2 route net" "$(has 'ip route replace 172.16.0.0/16 dev s3fd0 src 172.16.50.30 table 3300')" 1
chk "2 route default" "$(has 'ip route replace default via 172.16.0.254 dev s3fd0 table 3300')" 1
chk "2 rule" "$(has 'ip rule add from 172.16.50.30 lookup 3300')" 1
chk "2 accept" "$(has 'iptables -t raw -A S3-FRONT-DOOR -p tcp -d 172.16.50.30 --dport 8888 -j ACCEPT')" 1
chk "2 pmtu" "$(has 'iptables -t raw -A S3-FRONT-DOOR -p icmp --icmp-type fragmentation-needed -j ACCEPT')" 1
chk "2 arp" "$(has 'sysctl -q -w net.ipv4.conf.s3fd0.arp_ignore=1 net.ipv4.conf.s3fd0.arp_announce=2')" 1
chk "2 drop" "$(has 'iptables -t raw -A S3-FRONT-DOOR -j DROP')" 1
chk "2 first in PREROUTING" "$(has 'iptables -t raw -I PREROUTING 1 -i s3fd0 -j S3-FRONT-DOOR')" 1
chk "2 accept before drop" "$(( $(grep -n -- 'icmp-type fragmentation-needed' "$LOG" | head -1 | cut -d: -f1) + 1 ))" "$(grep -n -- 'S3-FRONT-DOOR -j DROP' "$LOG" | head -1 | cut -d: -f1)"
chk "2 started" "$(has 'systemctl restart haproxy-s3-front-door')" 1
chk "2 conf bind" "$(grep -cx '  bind 172.16.50.30:8888' "$S3FD_CONF")" 1
chk "2 conf tcp" "$(grep -cx '  mode tcp' "$S3FD_CONF")" 1
chk "2 conf backend" "$(grep -cx '  server rgw 10.32.50.10:8888 check' "$S3FD_CONF")" 1
chk "2 conf one server" "$(grep -c '^  server ' "$S3FD_CONF")" 1
chk "2 conf no tls" "$(grep -c 'ssl' "$S3FD_CONF")" 0
chk "2 conf no http mode" "$(grep -c 'mode http' "$S3FD_CONF")" 0
chk "2 catalogue service" "$(count 'openstack service create --name s3-front-door')" 1
chk "2 catalogue endpoint" "$(has 'openstack endpoint create --region RegionOne s3-front-door public http://172.16.50.30:8888')" 1
chk "2 state" "$(cat "$S3FD_ENDPOINT_STATE")" "http://172.16.50.30:8888"
chk "2 firewall before address" "$([ "$(grep -n 'iptables -t raw -I PREROUTING' "$LOG" | head -1 | cut -d: -f1)" -lt "$(grep -n 'ip addr add' "$LOG" | head -1 | cut -d: -f1)" ] && echo y)" "y"

# 3. untagged, no gateway: no tag, no reply path
reset
run 172.16.50.30/16 0 "" "" 10.32.50.10 RegionOne
chk "3 rc" "$RC" 0
chk "3 untagged" "$(has 'ovs-vsctl --timeout=10 --may-exist add-port provider s3fd0 -- set interface s3fd0 type=internal')" 1
chk "3 no route" "$(count 'ip route replace')" 0
chk "3 no rp_filter" "$(count 'rp_filter')" 0

# 4. TLS with the admin's certificate
reset
run 172.16.50.30/16 90 "" "$T/good.pem" 10.32.50.10 RegionOne
chk "4 rc" "$RC" 0
chk "4 pem installed" "$(count "install -m 0640 -o root -g haproxy $T/good.pem")" 1
chk "4 conf ssl" "$(grep -cx "  bind 172.16.50.30:8888 ssl crt $S3FD_PEM" "$S3FD_CONF")" 1
chk "4 conf min tls" "$(grep -c 'ssl-min-ver TLSv1.2' "$S3FD_CONF")" 1
chk "4 catalogue https" "$(cat "$S3FD_ENDPOINT_STATE")" "https://172.16.50.30:8888"

# 5. a bad setting or a bad certificate changes nothing
for bad in "172.16.50.30|90||" "172.16.50.30/16|5000||" "172.16.50.30/16|x||" "172.16.50.30/16|90|gw|" "172.16.50.30/16|90|172.17.0.254|" \
           "172.16.50.30/16|90||$T/missing.pem" "172.16.50.30/16|90||$T/mismatch.pem" "172.16.50.30/16|90||$T/nokey.pem" "172.16.50.30/16|90||/etc/haproxy/s3-front-door.pem"; do
    reset
    IFS='|' read -r cidr vlan gateway cert <<<"$bad"
    run "$cidr" "$vlan" "$gateway" "$cert" 10.32.50.10 RegionOne
    chk "5 rc [$bad]" "$RC" 1
    chk "5 untouched [$bad]" "$(wc -c < "$LOG" | tr -d ' ')" 0
done
reset
run 172.16.50.30/16 90 "" "" "" RegionOne
chk "5 no backend rc" "$RC" 1
chk "5 no backend untouched" "$(wc -c < "$LOG" | tr -d ' ')" 0

# 6. haproxy fails to start: what was built is taken back, nothing is catalogued
reset
RESTART_RC=1
run 172.16.50.30/16 90 172.16.0.254 "" 10.32.50.10 RegionOne
chk "6 rc" "$RC" 1
chk "6 port removed" "$(has 'ovs-vsctl --timeout=10 --if-exists del-port provider s3fd0')" 2
chk "6 chain removed" "$(has 'iptables -t raw -X S3-FRONT-DOOR')" 2
chk "6 conf removed" "$([ -e "$S3FD_CONF" ] && echo y)" ""
chk "6 not catalogued" "$(count 'openstack endpoint create')" 0

# 7. run again with the same settings: one endpoint, the same result
reset
run 172.16.50.30/16 90 172.16.0.254 "" 10.32.50.10 RegionOne
run 172.16.50.30/16 90 172.16.0.254 "" 10.32.50.10 RegionOne
chk "7 one endpoint" "$(grep -c . "$ENDPOINTS")" 1
chk "7 one create" "$(count 'openstack endpoint create')" 1
chk "7 rebuilt" "$(count 'add-port provider s3fd0')" 2

# 8. the address changes: the old endpoint goes, the new one is added
run 172.16.50.31/16 90 172.16.0.254 "" 10.32.50.10 RegionOne
chk "8 one endpoint" "$(cut -d' ' -f2 "$ENDPOINTS")" "http://172.16.50.31:8888"
chk "8 state" "$(cat "$S3FD_ENDPOINT_STATE")" "http://172.16.50.31:8888"
chk "8 new mac" "$(has 'ip link set s3fd0 address 02:fd:ac:10:32:1f')" 1

# 9. a catalogue entry another controller made stays
reset
echo "id-other http://172.16.50.40:8888" > "$ENDPOINTS"
run 172.16.50.30/16 90 "" "" 10.32.50.10 RegionOne
chk "9 both listed" "$(grep -c . "$ENDPOINTS")" 2
s3_front_door_down 2>/dev/null
chk "9 only the other left" "$(cut -d' ' -f2 "$ENDPOINTS")" "http://172.16.50.40:8888"

# 10. off: port, rules, haproxy and the catalogue entry go
reset
run 172.16.50.30/16 90 172.16.0.254 "$T/good.pem" 10.32.50.10 RegionOne
: > "$LOG"
s3_front_door_down 2>/dev/null
chk "10 stopped" "$(has 'systemctl stop haproxy-s3-front-door')" 1
chk "10 port" "$(has 'ovs-vsctl --timeout=10 --if-exists del-port provider s3fd0')" 1
chk "10 rule detached" "$(has 'iptables -t raw -D PREROUTING -i s3fd0 -j S3-FRONT-DOOR')" 1
chk "10 chain flushed" "$(has 'iptables -t raw -F S3-FRONT-DOOR')" 1
chk "10 chain removed" "$(has 'iptables -t raw -X S3-FRONT-DOOR')" 1
chk "10 routes" "$(has 'ip route flush table 3300')" 1
chk "10 conf" "$([ -e "$S3FD_CONF" ] && echo y)" ""
chk "10 pem" "$([ -e "$S3FD_PEM" ] && echo y)" ""
chk "10 endpoint" "$(grep -c . "$ENDPOINTS")" 0
chk "10 state" "$([ -e "$S3FD_ENDPOINT_STATE" ] && echo y)" ""

# 11. Keystone does not answer: the state is kept, so the next commit finishes the job
reset
run 172.16.50.30/16 90 "" "" 10.32.50.10 RegionOne
KEYSTONE_RC=1
s3_front_door_down 2>/dev/null
chk "11 state kept on down" "$(cat "$S3FD_ENDPOINT_STATE")" "http://172.16.50.30:8888"
chk "11 endpoint kept on down" "$(grep -c . "$ENDPOINTS")" 1
run 172.16.50.31/16 90 "" "" 10.32.50.10 RegionOne
chk "11 state kept on change" "$(cat "$S3FD_ENDPOINT_STATE")" "http://172.16.50.30:8888"
chk "11 old endpoint kept" "$(cut -d' ' -f2 "$ENDPOINTS")" "http://172.16.50.30:8888"
KEYSTONE_RC=0
run 172.16.50.31/16 90 "" "" 10.32.50.10 RegionOne
chk "11 retried" "$(cut -d' ' -f2 "$ENDPOINTS")" "http://172.16.50.31:8888"

# 12. the iptables snapshot is rewritten under the shared lock, and only when one exists
reset
echo old > "$S3FD_IPT_STATE"
run 172.16.50.30/16 90 "" "" 10.32.50.10 RegionOne
chk "12 locked" "$(count "flock -x -w 60 200")" 2
chk "12 saved" "$(cat "$S3FD_IPT_STATE")" "saved"
reset
run 172.16.50.30/16 90 "" "" 10.32.50.10 RegionOne
chk "12 no snapshot no save" "$(count 'iptables-save')" 0

# 13. off on a node that never had one: Keystone is not asked
reset
s3_front_door_down 2>/dev/null
chk "13 no keystone" "$(count 'openstack')" 0
chk "13 port" "$(has 'ovs-vsctl --timeout=10 --if-exists del-port provider s3fd0')" 1

echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
