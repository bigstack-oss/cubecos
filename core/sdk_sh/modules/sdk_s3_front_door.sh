# CUBE SDK

# PROG must be set before sourcing this file
if [ -z "$PROG" ] ; then
    echo "Error: PROG not set" >&2
    exit 1
fi

# The S3 front door (s3.frontdoor.*, issue #2508).
#
# A person on the customer network reaches Ceph RGW's S3 port, and nothing else on the controller,
# through an address of that network on this controller:
#   - an OVS internal port on the provider bridge, tagged with the customer VLAN, with a MAC
#     derived from the address (OVN keeps a MAC_Binding per IP, which goes stale when the port
#     comes back with another MAC)
#   - a TCP-mode haproxy of its own, so the S3 Host header reaches RGW unchanged and the AWS CLI's
#     signature verifies; it is not haproxy.cfg, which config_haproxy regenerates from code
#   - the S3-FRONT-DOOR chain (raw table), which accepts the S3 port on that interface and drops the rest
#   - a routing table that answers clients on other subnets through the customer gateway
# config_s3_front_door calls s3_front_door_up on every commit and boot, and s3_front_door_down when
# the feature is off. Both are safe to run again.

S3FD_IFACE=s3fd0
S3FD_BRIDGE=provider
S3FD_PORT=8888
S3FD_CHAIN=S3-FRONT-DOOR
S3FD_TABLE=3300
S3FD_UNIT=haproxy-s3-front-door
S3FD_CONF=/etc/haproxy/s3-front-door.cfg
S3FD_PEM=/etc/haproxy/s3-front-door.pem
S3FD_ENDPOINT_STATE=/etc/appliance/state/s3_front_door_endpoint
S3FD_SERVICE=s3-front-door
S3FD_IPT_STATE=/run/iptables
S3FD_IPT_LOCK=/run/network_ipt_serviceint.lock

_s3fd_err()
{
    echo "Error: s3 front door: $*" >&2
}

_s3fd_ip_to_int()
{
    local a b c d
    IFS=. read -r a b c d <<<"$1"
    echo $(( (10#$a << 24) | (10#$b << 16) | (10#$c << 8) | 10#$d ))
}

_s3fd_is_ipv4()
{
    local octet
    [[ "$1" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] || return 1
    for octet in ${1//./ } ; do
        [ "$((10#$octet))" -le 255 ] || return 1
    done
}

_s3fd_is_cidr()
{
    local prefix=${1#*/}
    [[ "$1" == */* ]] && _s3fd_is_ipv4 "${1%/*}" && [[ "$prefix" =~ ^[0-9]+$ ]] && [ "$prefix" -ge 1 ] && [ "$prefix" -le 30 ]
}

# 172.16.50.30/16 -> 172.16.0.0/16
_s3fd_network()
{
    local addr=${1%/*} prefix=${1#*/}
    local mask=$(( (0xFFFFFFFF << (32 - prefix)) & 0xFFFFFFFF ))
    local net=$(( $(_s3fd_ip_to_int "$addr") & mask ))
    echo "$(( net >> 24 )).$(( (net >> 16) & 255 )).$(( (net >> 8) & 255 )).$(( net & 255 ))/$prefix"
}

# _s3fd_in_network <address> <address/prefix>
_s3fd_in_network()
{
    local prefix=${2#*/}
    local mask=$(( (0xFFFFFFFF << (32 - prefix)) & 0xFFFFFFFF ))
    [ $(( $(_s3fd_ip_to_int "$1") & mask )) -eq $(( $(_s3fd_ip_to_int "${2%/*}") & mask )) ]
}

# 02:fd:<the four octets of the address in hex>: locally administered, and different per address
_s3fd_mac()
{
    local a b c d
    IFS=. read -r a b c d <<<"${1%/*}"
    printf '02:fd:%02x:%02x:%02x:%02x' "$((10#$a))" "$((10#$b))" "$((10#$c))" "$((10#$d))"
}

# A PEM with the certificate (and its intermediates) and its unencrypted private key, the form
# haproxy's crt takes.
_s3fd_cert_check()
{
    local pem=$1

    if [ ! -s "$pem" ] ; then
        _s3fd_err "certificate $pem not found"
        return 1
    fi
    if ! openssl x509 -in "$pem" -noout 2>/dev/null ; then
        _s3fd_err "$pem holds no PEM certificate"
        return 1
    fi
    if ! openssl x509 -in "$pem" -noout -checkend 0 >/dev/null ; then
        _s3fd_err "the certificate in $pem has expired"
        return 1
    fi
    if ! openssl pkey -in "$pem" -passin pass: -pubout 2>/dev/null | cmp -s - <(openssl x509 -in "$pem" -noout -pubkey) ; then
        _s3fd_err "$pem holds no unencrypted private key for its certificate"
        return 1
    fi
}

# _s3fd_conf_render <address> <backend> <tls: yes|no>
_s3fd_conf_render()
{
    local addr=$1 backend=$2 tls=$3
    local bind="$addr:$S3FD_PORT"

    {
        echo "global"
        echo "  chroot /var/lib/haproxy"
        echo "  pidfile /run/$S3FD_UNIT.pid"
        echo "  user haproxy"
        echo "  group haproxy"
        if [ "$tls" = yes ] ; then
            bind="$bind ssl crt $S3FD_PEM"
            echo "  ssl-default-bind-options ssl-min-ver TLSv1.2 no-tls-tickets"
        fi
        echo ""
        echo "defaults"
        echo "  mode tcp"
        echo "  timeout connect 5s"
        echo "  timeout client 5m"
        echo "  timeout server 5m"
        echo ""
        echo "frontend s3_front_door"
        echo "  bind $bind"
        echo "  default_backend rgw"
        echo ""
        echo "backend rgw"
        echo "  server rgw $backend:$S3FD_PORT check"
    } > "$S3FD_CONF"
}

# Under the lock network_ipt_serviceint takes, so the two never write the snapshot together.
_s3fd_ipt_snapshot()
{
    [ -e $S3FD_IPT_STATE ] || return 0
    (
        flock -x -w 60 200 || exit 1
        iptables-save > $S3FD_IPT_STATE.new && mv -f $S3FD_IPT_STATE.new $S3FD_IPT_STATE
    ) 200>$S3FD_IPT_LOCK
}

# The chain holds the S3 port and nothing else for this interface. It lives in the raw table, which
# runs before conntrack and before every filter-table rule, so no jump kube-router or kube-proxy
# put first in INPUT (the node ports, the cluster's accepts) can answer on this address, and
# network_ipt_serviceint, which rebuilds only the filter chains, does not touch it.
_s3fd_firewall_up()
{
    local addr=$1
    iptables -t raw -n --list $S3FD_CHAIN >/dev/null 2>&1 || iptables -t raw -N $S3FD_CHAIN || return 1
    iptables -t raw -F $S3FD_CHAIN
    iptables -t raw -A $S3FD_CHAIN -p tcp -d "$addr" --dport $S3FD_PORT -j ACCEPT || return 1
    iptables -t raw -A $S3FD_CHAIN -p icmp --icmp-type fragmentation-needed -j ACCEPT || return 1
    iptables -t raw -A $S3FD_CHAIN -j DROP || return 1
    iptables -t raw -C PREROUTING -i $S3FD_IFACE -j $S3FD_CHAIN 2>/dev/null || iptables -t raw -I PREROUTING 1 -i $S3FD_IFACE -j $S3FD_CHAIN || return 1
    _s3fd_ipt_snapshot
}

_s3fd_firewall_down()
{
    while iptables -t raw -D PREROUTING -i $S3FD_IFACE -j $S3FD_CHAIN 2>/dev/null ; do :; done
    iptables -t raw -F $S3FD_CHAIN 2>/dev/null
    iptables -t raw -X $S3FD_CHAIN 2>/dev/null
    _s3fd_ipt_snapshot
}

# _s3fd_net_up <cidr> <vlan> <gateway>
_s3fd_net_up()
{
    local cidr=$1 vlan=$2 gateway=$3
    local addr=${cidr%/*}
    local tag=""
    [ "$vlan" -eq 0 ] || tag="tag=$vlan"

    ovs-vsctl --timeout=10 --may-exist add-port $S3FD_BRIDGE $S3FD_IFACE $tag -- set interface $S3FD_IFACE type=internal || return 1
    ip link set $S3FD_IFACE address "$(_s3fd_mac "$cidr")" || return 1
    # only the S3 address answers here: no IPv6 link-local for SERVICE-INT's IPv4-only rules to miss
    sysctl -q -w net.ipv6.conf.$S3FD_IFACE.disable_ipv6=1
    # the provider bridge shares this segment when the VLAN is untagged: answer ARP only for our own address
    sysctl -q -w net.ipv4.conf.$S3FD_IFACE.arp_ignore=1 net.ipv4.conf.$S3FD_IFACE.arp_announce=2
    ip addr flush dev $S3FD_IFACE
    ip addr add "$cidr" dev $S3FD_IFACE || return 1
    ip link set $S3FD_IFACE up || return 1

    [ -n "$gateway" ] || return 0

    # a client on another subnet is answered through the gateway, not out of the management NIC
    sysctl -q -w net.ipv4.conf.$S3FD_IFACE.rp_filter=2
    ip route replace "$(_s3fd_network "$cidr")" dev $S3FD_IFACE src "$addr" table $S3FD_TABLE || return 1
    ip route replace default via "$gateway" dev $S3FD_IFACE table $S3FD_TABLE || return 1
    ip rule show | grep -q "from $addr lookup $S3FD_TABLE" || ip rule add from "$addr" lookup $S3FD_TABLE || return 1
}

_s3fd_net_down()
{
    while ip rule del lookup $S3FD_TABLE 2>/dev/null ; do :; done
    ip route flush table $S3FD_TABLE 2>/dev/null
    ovs-vsctl --timeout=10 --if-exists del-port $S3FD_BRIDGE $S3FD_IFACE
}

# The interface goes first: the firewall stays until nothing is left to protect.
_s3fd_local_down()
{
    systemctl stop $S3FD_UNIT 2>/dev/null
    rm -f $S3FD_CONF $S3FD_PEM
    _s3fd_net_down
    _s3fd_firewall_down
}

# Listed in Keystone's catalogue as service s3-front-door, one public endpoint per controller, so
# a client such as CubeUMP reads every front-door address of the cluster from it.
# Fails when Keystone does not answer, so a caller never mistakes that for "no endpoint".
_s3fd_catalogue_ids()
{
    local listing
    listing=$($OPENSTACK endpoint list --service $S3FD_SERVICE --interface public -f value -c ID -c URL) || return 1
    awk -v url="$1" '$2 == url {print $1}' <<<"$listing"
}

# _s3fd_catalogue_set <url> <region>
_s3fd_catalogue_set()
{
    local url=$1 region=$2 old="" ids id

    [ ! -s $S3FD_ENDPOINT_STATE ] || old=$(cat $S3FD_ENDPOINT_STATE)

    $OPENSTACK service show $S3FD_SERVICE >/dev/null 2>&1 ||
        $OPENSTACK service create --name $S3FD_SERVICE --description "S3 front door on the customer network" $S3FD_SERVICE >/dev/null || return 1

    if [ -n "$old" ] && [ "$old" != "$url" ] ; then
        ids=$(_s3fd_catalogue_ids "$old") || return 1
        for id in $ids ; do
            $OPENSTACK endpoint delete "$id" || return 1
        done
    fi
    ids=$(_s3fd_catalogue_ids "$url") || return 1
    [ -n "$ids" ] || $OPENSTACK endpoint create --region "$region" $S3FD_SERVICE public "$url" >/dev/null || return 1
    echo "$url" > $S3FD_ENDPOINT_STATE
}

_s3fd_catalogue_clear()
{
    local url ids id

    [ -s $S3FD_ENDPOINT_STATE ] || return 0
    url=$(cat $S3FD_ENDPOINT_STATE)
    ids=$(_s3fd_catalogue_ids "$url") || return 1
    for id in $ids ; do
        $OPENSTACK endpoint delete "$id" || return 1
    done
    rm -f $S3FD_ENDPOINT_STATE
}

# s3_front_door_up <address/prefix> <vlan, 0 for untagged> <gateway or ""> <certificate PEM or ""> <rgw address> <region>
s3_front_door_up()
{
    local cidr=$1 vlan=$2 gateway=$3 cert=$4 backend=$5 region=$6
    local addr=${cidr%/*} tls=no scheme=http

    _s3fd_is_cidr "$cidr" || { _s3fd_err "s3.frontdoor.address \"$cidr\" is not <address>/<prefix>"; return 1; }
    [[ "$vlan" =~ ^[0-9]+$ ]] && [ "$vlan" -le 4094 ] || { _s3fd_err "s3.frontdoor.vlan \"$vlan\" is not 0 to 4094"; return 1; }
    [ -z "$gateway" ] || _s3fd_is_ipv4 "$gateway" || { _s3fd_err "s3.frontdoor.gateway \"$gateway\" is not an IPv4 address"; return 1; }
    [ -z "$gateway" ] || _s3fd_in_network "$gateway" "$cidr" || { _s3fd_err "s3.frontdoor.gateway $gateway is not in $(_s3fd_network "$cidr")"; return 1; }
    _s3fd_is_ipv4 "$backend" || { _s3fd_err "no RGW address to forward to"; return 1; }
    [[ "$region" =~ ^[A-Za-z0-9._-]+$ ]] || { _s3fd_err "region \"$region\" is not a plain name"; return 1; }
    [ "$cert" != "$S3FD_PEM" ] || { _s3fd_err "s3.frontdoor.certificate must not be $S3FD_PEM, which this feature owns"; return 1; }
    if [ -n "$cert" ] ; then
        _s3fd_cert_check "$cert" || return 1
        tls=yes
        scheme=https
    fi

    # stopped first: a changed address, VLAN or certificate rebuilds rather than adds to the old one
    _s3fd_local_down
    if [ "$tls" = yes ] ; then
        install -m 0640 -o root -g haproxy "$cert" $S3FD_PEM || { _s3fd_local_down; return 1; }
    fi
    _s3fd_conf_render "$addr" "$backend" $tls

    if ! _s3fd_firewall_up "$addr" || ! _s3fd_net_up "$cidr" "$vlan" "$gateway" || ! systemctl restart $S3FD_UNIT ; then
        _s3fd_err "could not bring the front door up on $addr"
        _s3fd_local_down
        return 1
    fi

    _s3fd_catalogue_set "$scheme://$addr:$S3FD_PORT" "$region" || echo "Warning: s3 front door: the catalogue entry was not written, the next commit tries again" >&2
    return 0
}

s3_front_door_down()
{
    _s3fd_catalogue_clear || echo "Warning: s3 front door: the catalogue entry was not removed, the next commit tries again" >&2
    _s3fd_local_down
}
