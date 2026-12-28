# CUBE SDK

# PROG must be set before sourcing this file
if [ -z "$PROG" ] ; then
    echo "Error: PROG not set" >&2
    exit 1
fi

network_calculate_top()
{
    local router=$1
    local top=$2
    local netns=$3

    if [ "$VERBOSE" == "1" ] ; then
        $netns conntrack -L
    fi
    $netns conntrack -L 2>/dev/null | awk -v router=${router} -v top=${top} -v format=$FORMAT '
    $1=="tcp" {
        split($5, a, "=");
        split($6, b, "=");
        tcp_src[a[2]] += 1;
        tcp_dst[b[2]] += 1;
    }
    $1=="udp" {
        split($4, a, "=");
        split($5, b, "=");
        udp_src[a[2]] += 1;
        udp_dst[b[2]] += 1;
    }
    $1=="icmp" {
        split($4, a, "=");
        split($5, b, "=");
        icmp_src[a[2]] += 1;
        icmp_dst[b[2]] += 1;
    }
    $1=="unknown" {
        split($4, a, "=");
        split($5, b, "=");
        unknown_src[a[2]] += 1;
        unknown_dst[b[2]] += 1;
    }
    function sort(arr, num) {
        for (i = 0 ; i < num ; i++) {
            key = "";
            high = 0;
            for (k in arr) {
                if ((arr[k]+0) > high && length(k) > 1) {
                    high = arr[k]+0;
                    key = k;
                }
            }
            arr[i] = key " " high;
            delete arr[key];
        }
    }
    END {
        sort(tcp_src, top);
        sort(tcp_dst, top);
        sort(udp_src, top);
        sort(udp_dst, top);
        sort(icmp_src, top);
        sort(icmp_dst, top);
        sort(unknown_src, top);
        sort(unknown_dst, top);
        if (format == "pretty") {
            printf("\ntop tcp\n%-17s%6s    %-17s%6s\n", "source", "num", "destination", "num");
        }
        for (i = 0 ; i < top ; i++) {
            split(tcp_src[i], src, " ");
            split(tcp_dst[i], dst, " ");
            if (format == "pretty") {
                printf("%-17s%6s    %-17s%6s\n", src[1], src[2], dst[1], dst[2]);
            }
            if (format == "line") {
                if (src[2] > 0)
                  printf("vrouter.top,router=%s,proto=tcp,dir=src,ip=%s count=%d\n", router, src[1], src[2]);
                if (dst[2] > 0)
                  printf("vrouter.top,router=%s,proto=tcp,dir=dst,ip=%s count=%d\n", router, dst[1], dst[2]);
            }
        }
        if (format == "pretty") {
            printf("\ntop udp\n%-17s%6s    %-17s%6s\n", "source", "num", "destination", "num");
        }
        for (i = 0 ; i < top ; i++) {
            split(udp_src[i], src, " ");
            split(udp_dst[i], dst, " ");
            if (format == "pretty") {
                printf("%-17s%6s    %-17s%6s\n", src[1], src[2], dst[1], dst[2]);
            }
            if (format == "line") {
                if (src[2] > 0)
                  printf("vrouter.top,router=%s,proto=udp,dir=src,ip=%s count=%d\n", router, src[1], src[2]);
                if (dst[2] > 0)
                  printf("vrouter.top,router=%s,proto=udp,dir=dst,ip=%s count=%d\n", router, dst[1], dst[2]);
            }
        }
        if (format == "pretty") {
            printf("\ntop icmp\n%-17s%6s    %-17s%6s\n", "source", "num", "destination", "num");
        }
        for (i = 0 ; i < top ; i++) {
            split(icmp_src[i], src, " ");
            split(icmp_dst[i], dst, " ");
            if (format == "pretty") {
                printf("%-17s%6s    %-17s%6s\n", src[1], src[2], dst[1], dst[2]);
            }
            if (format == "line") {
                if (src[2] > 0)
                  printf("vrouter.top,router=%s,proto=icmp,dir=src,ip=%s count=%d\n", router, src[1], src[2]);
                if (dst[2] > 0)
                  printf("vrouter.top,router=%s,proto=icmp,dir=dst,ip=%s count=%d\n", router, dst[1], dst[2]);
            }
        }
        if (format == "pretty") {
            printf("\ntop unknown\n%-17s%6s    %-17s%6s\n", "source", "num", "destination", "num");
        }
        for (i = 0 ; i < top ; i++) {
            split(unknown_src[i], src, " ");
            split(unknown_dst[i], dst, " ");
            if (format == "pretty") {
                printf("%-17s%6s    %-17s%6s\n", src[1], src[2], dst[1], dst[2]);
            }
            if (format == "line") {
                if (src[2] > 0)
                  printf("vrouter.top,router=%s,proto=unknown,dir=src,ip=%s count=%d\n", router, src[1], src[2]);
                if (dst[2] > 0)
                  printf("vrouter.top,router=%s,proto=unknown,dir=dst,ip=%s count=%d\n", router, dst[1], dst[2]);
            }
        }
        if (format == "pretty") {
            printf("\n");
        }
    }'
}

network_virtual_router_stats()
{
    local top=${1:-5}
    local max=$(cat /proc/sys/net/netfilter/nf_conntrack_max)
    local sess_count=$(cat /proc/sys/net/netfilter/nf_conntrack_count)
    local sess_pcnt=$((sess_count*100/max))
    local total_count=$sess_count
    local netns=

    if [ "$FORMAT" == "pretty" ] ; then
        echo "default"
        echo "---------------------------------------------------------"
        echo "session: $sess_count(${sess_pcnt}%)"
        echo "   top$top:"
    fi
    if [ "$FORMAT" == "line" ] ; then
        printf "vrouter.stats,router=default sess_count=$sess_count,sess_pcnt=$sess_pcnt\n"
    fi
    network_calculate_top "default" $top

    readarray rt_array <<<"$($IP netns list | grep qrouter | awk '{print $1}'| sort)"
    declare -p rt_array > /dev/null
    for rt_entry in "${rt_array[@]}" ; do
        local rt_name=$(echo $rt_entry | tr -d '\n')
        [ ! -n "$rt_name" ] && continue
        netns="$IP netns exec $rt_name"
        if [ "$FORMAT" == "pretty" ] ; then
            echo $rt_name
            echo "---------------------------------------------------------"
        fi
        local rid=$(echo $rt_name | cut -d"-" -f2-)
        local router_ip=$($netns $IP addr | grep qg- | grep inet | egrep -v "/32" | awk '{print $2}' | awk -F'/' '{print $1}' )
        local router_port=$($netns $IP addr | grep qg- | grep inet | egrep -v "/32" | awk '{print $5}' )
        local gateway_ip=$($netns $IP addr | grep qr- | grep inet | egrep -v "/32" | awk '{print $2}' | awk -F'/' '{print $1}' )
        local gateway_port=$($netns $IP addr | grep qr- | grep inet | egrep -v "/32" | awk '{print $5}' )
        local fip_count=$($netns $IP addr | grep qg- | grep '/32' | awk '{print $2}' | awk -F'/' '{print $1}' | wc -l)
        sess_count=$($netns cat /proc/sys/net/netfilter/nf_conntrack_count)
        sess_pcnt=$((sess_count*100/max))
        if [ -n "$router_ip" ] ; then
            total_count=$(( total_count + sess_count ))
            if [ "$FORMAT" == "pretty" ] ; then
                echo "  state: active"
                echo "session: $sess_count(${sess_pcnt}%)"
                echo "    fip: $fip_count"
                # ha configs
                shell_name=$(ls /var/lib/neutron/ha_confs/$rid/ha_check_script_*.sh 2>/dev/null | awk -F'/' '{print $NF}')
                if [ -n "$shell_name" ] ; then
                    vrrp_pid=$(cat /var/lib/neutron/ha_confs/$rid.pid-vrrp 2>/dev/null)
                    shell_act=$(cat /var/lib/neutron/ha_confs/$rid/ha_check_script_*.sh 2>/dev/null | grep ping | awk '{print $1" "$6}')
                    echo "     ha: Keepalived_vrrp[$vrrp_pid]: $shell_name '$shell_act'"
                fi
                readarray gw_ip_array <<<"$($netns $IP addr | grep qr- | grep inet | egrep -v "/32" | awk '{print $2}' | awk -F'/' '{print $1}' )"
                declare -p gw_ip_array > /dev/null
                readarray gw_port_array <<<"$($netns $IP addr | grep qr- | grep inet | egrep -v "/32" | awk '{print $5}' )"
                declare -p gw_port_array > /dev/null
                for i in "${!gw_ip_array[@]}" ; do
                    local gw_ip=$(echo ${gw_ip_array[i]} | tr -d '\n')
                    local gw_port=$(echo ${gw_port_array[i]} | tr -d '\n')
                    if [ $i -eq 0 ] ; then
                        printf "  ports: (%14s) %15s <-> %15s (%14s)\n" "$router_port" "$router_ip" "$gw_ip" "$gw_port"
                    else
                        printf "  %40s -> %15s (%14s)\n" "" "$gw_ip" "$gw_port"
                    fi
                done
                echo "   top$top:"
            fi
            if [ "$FORMAT" == "line" ] ; then
                printf "vrouter.stats,router=$rt_name,router_ip=$router_ip fip_count=$fip_count,sess_count=$sess_count,sess_pcnt=$sess_pcnt\n"
            fi
            network_calculate_top $rt_name $top "$netns"
        else
            [ "$FORMAT" == "pretty" ] && printf "  state: backup\n\n"
        fi
    done

    [ "$FORMAT" == "pretty" ] && printf "total_count=$total_count max=$max\n\n" || /bin/true
}

network_host_ping()
{
    for h in $(cubectl node list | awk -F',' '{print $1}') ; do
        local attrs=$(cubectl node list -j | jq ".[] | select(.hostname==\"$h\")")
        local mgmt=$(ping -c 1 -w 1 $(echo $attrs | jq -r .ip.management) 2>/dev/null| tail -1 | awk '{print $4}' | cut -d '/' -f 2)
        local prov=$(ping -c 1 -w 1 $(echo $attrs | jq -r .ip.provider) 2>/dev/null| tail -1 | awk '{print $4}' | cut -d '/' -f 2)
        local over=$(ping -c 1 -w 1 $(echo $attrs | jq -r .ip.overlay) 2>/dev/null| tail -1 | awk '{print $4}' | cut -d '/' -f 2)
        local stor=$(ping -c 1 -w 1 $(echo $attrs | jq -r .ip.storage) 2>/dev/null| tail -1 | awk '{print $4}' | cut -d '/' -f 2)
        echo "host.health,proto=icmp,checker=$HOSTNAME,host=$h,type=management,ip=$(echo $attrs | jq -r .ip.management) resp=$mgmt"
        echo "host.health,proto=icmp,checker=$HOSTNAME,host=$h,type=storage,ip=$(echo $attrs | jq -r .ip.storage) resp=$stor"
        if [ "$(echo $attrs | jq -r .ip.provider)" != "null" ] ; then
            echo "host.health,proto=icmp,checker=$HOSTNAME,host=$h,type=provider,ip=$(echo $attrs | jq -r .ip.provider) resp=$prov"
        fi
        if [ "$(echo $attrs | jq -r .ip.overlay)" != "null" ] ; then
            echo "host.health,proto=icmp,checker=$HOSTNAME,host=$h,type=overlay,ip=$(echo $attrs | jq -r .ip.overlay) resp=$over"
        fi
    done
}

network_device_ping()
{
    if [ ! -f $DEV_LIST ] ; then
        return
    fi

    for ping in $(cat $DEV_LIST | grep -v "role=cube" | awk -F"ping=" '{print $2}' | awk -F',' '{print $1}') ; do
        ping=$(echo $ping | tr -d '\n' | tr -d '\r')
        if [ -n "$ping" ] ; then
            local h=$(cat $DEV_LIST | grep "ping=$ping" | awk -F"hostname=" '{print $2}' | awk -F',' '{print $1}' | tr -d '\n' | tr -d '\r')
            local s=$(cat $DEV_LIST | grep "ping=$ping" | awk -F"ip=" '{print $2}' | awk -F',' '{print $1}' | tr -d '\n' | tr -d '\r')
            local resp=$(ping -c 1 -w 1 $ping 2>/dev/null| tail -1 | awk '{print $4}' | cut -d '/' -f 2)
            if [ -z "$resp" ] ; then
                resp=-1
            fi
            if [ -n "$h" ] ; then
                echo "ipmi_sensor,name=ping_checker,host=$HOSTNAME,hostname=$h,ip=$ping resp=$resp"
            else
                echo "ipmi_sensor,name=ping_checker,host=$HOSTNAME,hostname=$s,ip=$ping resp=$resp"
            fi
        fi
    done
    for host in $(cat $DEV_LIST | grep -v "role=cube" | awk -F"hostname=" '{print $2}' | awk -F',' '{print $1}') ; do
        host=$(echo $host | tr -d '\n' | tr -d '\r')
        if [ -n "$host" ] ; then
            echo "ipmi_sensor,name=host_marker,host=$HOSTNAME,hostname=$host value=1"
        fi
    done
}

network_device_link()
{
    local file=$1

    if [ ! -f $file ] ; then
        return
    fi

    readarray ctrl_array <<<"$(cubectl node list -r control -j | jq -r .[].hostname | sort)"
    declare -p ctrl_array > /dev/null
    for ctrl_entry in "${ctrl_array[@]}" ; do
        local ctrl=$(echo $ctrl_entry | head -c -1)
        scp $file root@$ctrl:$DEV_LIST
        remote_run $ctrl hex_config bootstrap telegraf
    done
}

_init_network_chain()
{
    local chain="${1:-""}"

    if [ -z "$chain" ] ; then
        return 0
    fi

    iptables -n --list $chain >/dev/null 2>&1 || iptables -N $chain
    iptables -F $chain
}

_set_ipt_service_int()
{
    local chain=SERVICE-INT
    _init_network_chain "$chain"

    # we should allow all local traffics
    iptables -A $chain -i lo -j ACCEPT

    source hex_tuning $SETTINGS_TXT cubesys.controller.ip
    [ "x$T_cubesys_controller_ip" = "x" ] || iptables -A $chain -s $T_cubesys_controller_ip -j ACCEPT

    source hex_tuning $SETTINGS_TXT cubesys.control.vip
    [ "x$T_cubesys_control_vip" = "x" ] || iptables -A $chain -s $T_cubesys_control_vip -j ACCEPT

    # The control group is fixed at install (cubesys.control.addrs), but a control enters
    # `cubectl node list` only when its own join completes. cluster_map_update rebuilds this chain
    # on every add, so a rebuild between two control joins would drop the control still joining,
    # and with it its rabbitmq join_cluster on 25672: every control in the group is accepted too.
    source hex_tuning $SETTINGS_TXT cubesys.control.addrs
    for A in $( { tr ',' '\n' <<<"${T_cubesys_control_addrs:-}" ; cubectl node list -j | jq -r .[].ip.management ; } | grep -v '^$' | sort -u) ; do
        iptables -A $chain -s $A -j ACCEPT
    done

    local ipt_rc=/etc/appliance/state/iptables_service-int
    # -p tcp --dport 22 -j ACCEPT
    # -j DROP
    while read -r rule ; do
        [ -z "$rule" ] || iptables -A $chain $rule
    done < $ipt_rc

    iptables -A $chain -p tcp --match multiport --dports 5900:5999 -j DROP # drop all direct vnc access, except for internal nodes
    iptables -A $chain -p tcp --dport 3306 -j DROP # drop Database Open Access (database-open-access 3306)
    iptables -A $chain -p tcp --dport 13306 -j DROP # drop haproxy's galera check (galera-check.socket), except for internal nodes
    iptables -A $chain -p tcp --match multiport --dports 4444,4567,4568 -j DROP # drop Galera replication (4567) and the state transfers to a joiner (IST 4568, rsync SST 4444), except for internal nodes -- only the other controls connect, and none of them is encrypted
    iptables -A $chain -p tcp --dport 5672 -j DROP # drop AMQP Cleartext Authentication (amqp-cleartext-authentication 5672), except for internal nodes
    iptables -A $chain -p tcp --dport 5671 -j DROP # drop AMQPS (rabbitmq.ssl.enabled), except for internal nodes -- same reach as 5672, the transport is encrypted but the broker is still cluster-internal
    iptables -A $chain -p tcp --dport 15672 -j DROP # drop RabbitMQ management UI/API (rabbitmq-management 15672), except for internal nodes
    iptables -A $chain -p tcp --dport 25672 -j DROP # drop RabbitMQ Erlang distribution (erlang-distribution 25672), except for internal nodes
    iptables -A $chain -p tcp --dport 27017 -j DROP # drop MongoDB (mongod on the management address, and haproxy's VIP listener), except for internal nodes
    iptables -A $chain -p tcp --dport 11211 -j DROP # drop memcached (no authentication), except for internal nodes
    iptables -A $chain -p tcp --dport 9101 -j DROP # drop node_exporter (metrics and /debug/pprof), except for internal nodes -- prometheus scrapes it from the controls
    iptables -A $chain -p tcp --match multiport --dports 9273,9274 -j DROP # drop telegraf's prometheus endpoints (host and device metrics), except for internal nodes -- prometheus scrapes them from the controls
    iptables -A $chain -p tcp --match multiport --dports 6640,6641,6642 -j DROP # drop the OVS and OVN NB/SB databases (no authentication), except for internal nodes
    iptables -A $chain -p tcp --match multiport --dports 4369,15692 -j DROP # drop RabbitMQ's Erlang port mapper (epmd) and its prometheus endpoint, except for internal nodes
    iptables -A $chain -p tcp --match multiport --dports 9117,9150,9283,9290,9587 -j DROP # drop the apache, memcached, ceph-mgr, ipmi and ganesha exporters, except for internal nodes -- prometheus scrapes them from the controls
    iptables -A $chain -p tcp --match multiport --dports 9000,9100 -j DROP # drop the stats pages and /metrics of haproxy-ha (on the VIP) and haproxy, except for internal nodes -- prometheus scrapes them from the controls
    iptables -A $chain -p tcp --dport 2224 -j DROP # drop pcsd, except for internal nodes
    iptables -A $chain -p tcp --match multiport --dports 2181,9095 -j DROP # drop zookeeper and kafka, except for internal nodes
    # users reach both dashboards through haproxy (/ceph/, /opensearch-dashboards), and
    # OpenSearch Dashboards (5601) listens on loopback only
    iptables -A $chain -p tcp --match multiport --dports 7442,7443 -j DROP # drop the ceph dashboard (each mgr, and haproxy-ha's VIP listener), except for internal nodes
    iptables -A $chain -p tcp --match multiport --dports 8086,8890,9092 -j DROP # drop influxdb, the swift frontend and the kapacitor write proxy behind haproxy, except for internal nodes -- only cluster nodes call them
    iptables -A $chain -p tcp --match multiport --dports 9093,9094 -j DROP # drop Alertmanager's API (no authentication) and its cluster port, except for internal nodes -- only prometheus, cube-cos-api and the other controls' Alertmanagers call them
    iptables -A $chain -p udp --dport 9094 -j DROP # drop Alertmanager's cluster gossip, except for internal nodes
    iptables -A $chain -p udp --dport 5353 -j DROP # drop cube-cos-api's mDNS peer discovery, except for internal nodes -- go-micro joins its group on every interface
    iptables -A $chain -p tcp --dport 9090 -j DROP # drop lachesis's metrics, except for internal nodes
    iptables -A $chain -p tcp --match multiport --dports 953,5354 -j DROP # drop named's rndc and designate-mdns (zone transfers of every zone), except for internal nodes -- only the controls use them
    iptables -A $chain -p tcp --dport 3121 -j DROP # drop pacemaker_remoted on the compute nodes, except for internal nodes -- only the controls' remote-node connections dial it

    # etcd (12379 client, 12380 peer) also accepts the management subnet: a joining
    # node dials both to put itself in `cubectl node list`, and only then do the
    # members rebuild this chain (cluster_map_update)
    source hex_tuning $SETTINGS_TXT cubesys.management
    local mgmt_if=${T_cubesys_management:-}
    if [ -n "$mgmt_if" ] ; then
        source hex_tuning $SETTINGS_TXT net.if.addr.$mgmt_if
        source hex_tuning $SETTINGS_TXT net.if.mask.$mgmt_if
        local mgmt_addr=T_net_if_addr_${mgmt_if//[.-]/_} mgmt_mask=T_net_if_mask_${mgmt_if//[.-]/_}
        [ -z "${!mgmt_addr:-}" ] || [ -z "${!mgmt_mask:-}" ] || iptables -A $chain -p tcp --match multiport --dports 12379,12380 -s ${!mgmt_addr}/${!mgmt_mask} -j ACCEPT
    fi
    iptables -A $chain -p tcp --match multiport --dports 12379,12380 -j DROP # drop etcd client/peer (cube's config store), except for internal nodes and the management subnet
    iptables -A $chain -p icmp --icmp-type timestamp-request -j DROP # drop ICMP timestamp requests

    iptables -nv -L INPUT 2>/dev/null | grep -q $chain || iptables -A INPUT -j $chain
}

# The ports above that also listen on IPv6 ([::] or *), where SERVICE-INT does not reach: every
# interface with a link-local address -- the management NIC, the provider bridge, octavia-hm0,
# cni0 -- reaches them from its own segment. A port from the list above that starts listening on
# IPv6 belongs here too. Loopback is accepted as in the IPv4 chain: localhost and the node's own
# name resolve to ::1 first, so the health checks' curl to localhost:9090 would otherwise wait on
# ::1 before trying 127.0.0.1. Nodes reach each other over IPv4 only, so nothing else is accepted;
# and with only loopback accepted the chain can go first in INPUT, ahead of kube-router's accept.
_set_ip6t_service_int()
{
    local chain=SERVICE-INT

    ip6tables -n --list $chain >/dev/null 2>&1 || ip6tables -N $chain
    ip6tables -F $chain
    ip6tables -A $chain -i lo -j ACCEPT
    ip6tables -A $chain -p tcp --dport 2224 -j DROP # pcsd
    ip6tables -A $chain -p tcp --dport 2181 -j DROP # zookeeper
    ip6tables -A $chain -p tcp --dport 9090 -j DROP # lachesis's metrics
    ip6tables -A $chain -p tcp --dport 13306 -j DROP # haproxy's galera check (galera-check.socket)
    ip6tables -A $chain -p udp --dport 5353 -j DROP # cube-cos-api's mDNS peer discovery

    ip6tables -C INPUT -j $chain 2>/dev/null || ip6tables -I INPUT 1 -j $chain
}

_set_ipt_service_out()
{
    local chain=SERVICE-OUT
    _init_network_chain "$chain"

    # drop ICMP timestamp replies
    iptables -A "$chain" -p icmp --icmp-type timestamp-reply -j DROP

    iptables -nv -L OUTPUT 2>/dev/null | grep -q $chain || iptables -A OUTPUT -j $chain
}

# Run at cluster start, and on every node by cubesys's cluster_map_update trigger when a node joins
# or leaves. One rebuild at a time: two interleaved flush-and-append passes leave accepts behind the
# drops. health_k3s restores /run/iptables, which cluster start writes, when the live rules drift,
# so a later rebuild refreshes it too.
network_ipt_serviceint()
{
    (
        flock -x -w 60 200 || exit 1
        _set_ipt_service_int
        _set_ip6t_service_int
        _set_ipt_service_out
        [ ! -e /run/iptables ] || { iptables-save > /run/iptables.new && mv -f /run/iptables.new /run/iptables ; }
    ) 200>/run/network_ipt_serviceint.lock
}

network_ipt_restore()
{
    [ ! -e /run/iptables ] || iptables-restore < /run/iptables
}

# Air-gap simulation (validation): drop the node's egress to public dests so any
# install step reaching the internet fails; allow loopback + all private /
# link-local / multicast (driver + intra-cluster stay reachable). Driver-set via
# the airgap_sim marker; clear cluster-wide with
# `cubectl exec -p 'hex_sdk airgap_sim_clear'`. Idempotent.
airgap_sim_apply()
{
    touch /etc/appliance/state/airgap_sim
    # already fully applied? leave the chain untouched so DROP counters keep
    # accumulating -- re-applying with a flush zeroes them and makes air-gap
    # violations unauditable (the agent re-applies periodically)
    if [ "$(iptables -S CUBE_AIRGAP 2>/dev/null | grep -c .)" -eq 8 ] &&
       iptables -C OUTPUT -j CUBE_AIRGAP 2>/dev/null ; then
        return 0
    fi
    iptables -nL CUBE_AIRGAP >/dev/null 2>&1 && iptables -F CUBE_AIRGAP || iptables -N CUBE_AIRGAP
    iptables -A CUBE_AIRGAP -o lo -j RETURN
    local net
    for net in 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 169.254.0.0/16 224.0.0.0/4 ; do
        iptables -A CUBE_AIRGAP -d $net -j RETURN
    done
    iptables -A CUBE_AIRGAP -j DROP
    iptables -C OUTPUT -j CUBE_AIRGAP 2>/dev/null || iptables -I OUTPUT 1 -j CUBE_AIRGAP
}

airgap_sim_clear()
{
    rm -f /etc/appliance/state/airgap_sim
    while iptables -C OUTPUT -j CUBE_AIRGAP 2>/dev/null ; do iptables -D OUTPUT -j CUBE_AIRGAP ; done
    iptables -F CUBE_AIRGAP 2>/dev/null
    iptables -X CUBE_AIRGAP 2>/dev/null
}

# Bond health.
#
# The failure this exists for: a control node sat unreachable for 14 hours with
# every conventional signal healthy -- both slaves UP/LOWER_UP at 1000Mbps, MII
# Status up, the provider bridge holding the management IP, OVS forwarding with a
# NORMAL flow. The bond had simply stopped carrying traffic. Recovery both times
# was a slave bounce, which forces LACP to renegotiate and the driver to reselect
# an aggregator.
#
# The signal is REACHABILITY, not any LACP state variable. Two candidates were
# tried and both give false healthies:
#
#   Actor Churn State  -- reads "churned" on perfectly healthy nodes here, because
#                         a bond whose partner never answers LACPDUs runs
#                         permanently defaulted.
#   Synchronization bit of the active aggregator's actor port state -- measured
#                         reporting "synced" on a node that could not reach its
#                         own default gateway, because which aggregator is active
#                         matters more than whether it synchronized.
#
# So the aggregator details below are logged as diagnostics only. Nothing decides
# on them.
# The one bond this watchdog is allowed to touch: the bond carrying the management
# path, or empty if the management path is not on a bond at all.
#
# Scope matters because the signal and the action are about different things.
# _network_bond_reachable() pings the default gateway and the cluster peers, all of
# which leave over the default route -- so its answer is about *that* path, and says
# nothing about any other bond. Bouncing every entry in bonding_masters on a
# node-level signal is therefore unsound in both directions: a storage or overlay
# bond can be perfectly healthy at that moment, the order of bonding_masters is not
# defined so it may be bounced first, and each slave costs 5s down plus 12s up. On a
# separate bond still carrying Ceph traffic that is new harm, inflicted because a
# different path failed.
#
# Multiple bonds are a supported topology -- BondingConfig is a map keyed by bond
# name and the firsttime CLI offers create/remove/update over it -- so this is not
# hypothetical. Other bonds are also the ones with no guaranteed ping peer: nothing
# promises a storage network answers ICMP, which is exactly the untrustworthy-signal
# case BOND_REACHABLE_SEEN exists for.
#
# Resolution walks down from the default route's device. That device is an OVS bridge
# in the shipped topology (the bond is an OVS port of `provider`, which holds the
# management address), and OVS bridges expose no lower_* links, so ovs-vsctl has to be
# asked; the lower_* walk covers a Linux bridge or VLAN stacked over a bond. Returning
# empty when nothing resolves is deliberate -- the watchdog then does nothing, which is
# the safe direction for a repair that briefly drops the link.
_network_mgmt_bond()
{
    local dev port lower

    dev=$(ip route show default 2>/dev/null | awk '/default/{print $5; exit}')
    [ -n "$dev" ] || return 0

    # the default route may sit directly on the bond
    [ -d "/sys/class/net/$dev/bonding" ] && { echo "$dev" ; return 0 ; }

    # an OVS bridge: the bond is one of its ports
    if ovs-vsctl br-exists "$dev" 2>/dev/null ; then
        for port in $(ovs-vsctl list-ports "$dev" 2>/dev/null) ; do
            [ -d "/sys/class/net/$port/bonding" ] && { echo "$port" ; return 0 ; }
        done
    fi

    # a linux bridge or a vlan: follow the kernel's lower links one level at a time
    for lower in /sys/class/net/$dev/lower_* ; do
        [ -e "$lower" ] || continue
        lower=${lower##*/lower_}
        [ -d "/sys/class/net/$lower/bonding" ] && { echo "$lower" ; return 0 ; }
        if ovs-vsctl br-exists "$lower" 2>/dev/null ; then
            for port in $(ovs-vsctl list-ports "$lower" 2>/dev/null) ; do
                [ -d "/sys/class/net/$port/bonding" ] && { echo "$port" ; return 0 ; }
            done
        fi
    done

    return 0
}

# At least one slave with MII up. A bond whose every slave is physically down is a
# cabling or NIC fault; bouncing cannot help and must not be attempted.
_network_bond_has_live_slave()
{
    local bond=$1 f=/proc/net/bonding/$bond
    [ -r "$f" ] || return 1
    awk '/^Slave Interface:/{s=1} s&&/^MII Status: up/{found=1} END{exit(found?0:1)}' "$f"
}

# Every IPv4 address configured on this node, space-padded for substring matching.
_network_local_addrs()
{
    echo " $(ip -4 -o addr show 2>/dev/null | awk '{split($4,a,"/"); print a[1]}' | tr '\n' ' ') "
}

# Persistent proof that this node's bonded network has ever carried traffic.
# Created the first time a target actually replies, and never removed.
#
# _network_bond_reachable() already refuses to act when there is nothing to test
# against, but "the only target exists and never answers ICMP" falls on the other
# side of that check and looks identical to a black-holed bond -- forever. On a
# single-node cluster CUBE_NODE_LIST_IPS holds only this node's own address, so
# every peer is correctly excluded as local and the default gateway is the only
# target; a gateway that filters ICMP then pins the check at unreachable for the
# life of the node, and the watchdog bounces the slaves every holdoff period on a
# perfectly healthy node. Reproduced on jim-1cc by dropping echo-requests to the
# gateway alone: both slaves MII up, the provider bridge holding the management IP
# and an ssh session live over the bond, and network_bond_check returned 1.
#
# Requiring one observed reply before ever arming separates the fault this exists
# for -- was carrying traffic, then stopped -- from "was never measurable". A node
# that comes up already wedged is therefore left alone, which is the right call:
# it is indistinguishable from the filtered-gateway case, and unlike a node that
# broke after months of working there is no evidence a bounce would help.
#
# Lives under $STATE_DIR rather than /run because it has to survive a reboot and
# an A/B upgrade -- a node does not become unmeasurable because it restarted.
BOND_REACHABLE_SEEN=${BOND_REACHABLE_SEEN:-$STATE_DIR/network_bond_reachable_seen}

# Record the first observed reply. Always returns 0 so it can be chained onto a
# success path without changing what the caller sees.
_network_bond_mark_seen()
{
    [ -e "$BOND_REACHABLE_SEEN" ] || : > "$BOND_REACHABLE_SEEN" 2>/dev/null
    return 0
}

# Ground truth: can this node reach anything over its bonded network? The default
# gateway first, then every other cluster node. Returns 0 if ANY answers, and also
# 0 when there is nothing to test against -- an isolated or half-configured node
# must not be flapped by a watchdog that has no way to know better.
#
# Local addresses are excluded, and that exclusion is the whole correctness of this
# function: pinging an address configured on this host succeeds through the
# loopback path even when the bond is carrying nothing, so a self-ping is a
# guaranteed false healthy. An earlier version compared only against
# `hostname -i`, which does not cover every configured address -- on a single-node
# cluster CUBE_NODE_LIST_IPS holds this node's own IP, the comparison missed, and
# the watchdog reported a black-holed node as reachable and never fired.
_network_bond_reachable()
{
    local gw peer targets=0 locals
    locals=$(_network_local_addrs)

    gw=$(ip route show default 2>/dev/null | awk '/default/{print $3; exit}')
    case "$locals" in
        *" $gw "*) gw="" ;;
    esac
    if [ -n "$gw" ] ; then
        targets=1
        ping -c 1 -W 2 "$gw" >/dev/null 2>&1 && { _network_bond_mark_seen ; return 0 ; }
    fi

    for peer in "${CUBE_NODE_LIST_IPS[@]}" ; do
        case "$locals" in
            *" $peer "*) continue ;;
        esac
        targets=1
        ping -c 1 -W 2 "$peer" >/dev/null 2>&1 && { _network_bond_mark_seen ; return 0 ; }
    done

    # No target answered. Returning 0 here means "nothing to test against", which is
    # not evidence of health -- deliberately not marked as an observed reply.
    [ $targets -eq 0 ] && return 0
    return 1
}

# One line of aggregator detail per bond, for the log. Diagnostic only.
_network_bond_detail()
{
    local bond=$1 f=/proc/net/bonding/$bond
    [ -r "$f" ] || return 0
    awk '
        /Active Aggregator Info:/ { inhdr = 1 ; next }
        inhdr && /Aggregator ID:/ { active = $3 ; inhdr = 0 ; next }
        /^Slave Interface:/       { slave = $3 ; next }
        /^MII Status:/            { if (slave != "") mii[slave] = $3 ; next }
        /^Aggregator ID:/         { agg[slave] = $3 ; next }
        /details actor lacp pdu:/ { actor = 1 ; next }
        actor && /port state:/    { ps[slave] = $3 ; actor = 0 }
        END {
            printf "active_agg=%s", active
            for (s in ps) printf " %s(agg=%s,mii=%s,ps=%s)", s, agg[s], mii[s], ps[s]
        }
    ' "$f"
}

# 0 = this node's bonded network is carrying traffic, 1 = it is not.
# Also the operator command:  hex_sdk network_bond_check
#
# Reports through log_* rather than stdout because the caller that matters is cron,
# which discards both streams -- an echo here is thrown away exactly when the
# diagnostic is worth having. The healthy path is log_debug so a check running every
# two minutes on every node does not become its own log volume problem; the failing
# path is log_error and carries the aggregator detail with it.
network_bond_check()
{
    local bond detail=
    bond=$(_network_mgmt_bond)
    if [ -z "$bond" ] ; then
        # Either no bond at all, or the management path does not run over one. Both
        # are healthy as far as this check is concerned: the reachability signal only
        # speaks about the management path, so with no bond under it there is nothing
        # here to diagnose and nothing that a bounce could fix.
        log_debug "network_bond_check: no bond on the management path"
        return 0
    fi

    detail="$bond: $(_network_bond_detail "$bond")"

    if _network_bond_reachable ; then
        log_debug "network_bond_check: bonded network reachable [$detail]"
        return 0
    fi
    log_error "network_bond_check: bonded network UNREACHABLE, no reply from the default gateway or any peer [$detail]"
    return 1
}

# Bounce the slaves one at a time to force LACP renegotiation and aggregator
# reselection, stopping as soon as the node can reach something again. Only ever
# runs on a bond that is already carrying nothing.
network_bond_repair()
{
    local bond slaves s
    bond=$(_network_mgmt_bond)
    [ -n "$bond" ] || {
        log_error "network_bond_repair: no bond on the management path, nothing this can repair"
        return 1
    }

    _network_bond_has_live_slave "$bond" || {
        log_error "network_bond_repair: $bond has no slave with MII up, this is a link fault a bounce cannot fix"
        return 1
    }

    slaves=$(cat /sys/class/net/$bond/bonding/slaves 2>/dev/null)
    log_error "network_bond_repair: $bond is not carrying traffic, bouncing [$slaves]"
    for s in $slaves ; do
        ip link set "$s" down 2>/dev/null
        sleep 5
        ip link set "$s" up 2>/dev/null
        sleep 12
        if _network_bond_reachable ; then
            log_info "network_bond_repair: $bond reachable again after bouncing $s [$(_network_bond_detail "$bond")]"
            return 0
        fi
    done
    log_error "network_bond_repair: $bond still unreachable after bouncing every slave"
    return 1
}

# cron entry point. Deliberately not wired into the health SDK: every repair path
# there is driven from a *reachable* node over ssh, and a node whose bond has
# stopped carrying traffic is by definition not reachable -- it has to fix itself,
# locally, with no dependency on the telemetry or cluster stack.
network_bond_watchdog()
{
    local now fails stamp=/run/network_bond_watchdog.last
    local counter=/run/network_bond_watchdog.fails

    [ -n "$(_network_mgmt_bond)" ] || return 0
    if network_bond_check >/dev/null 2>&1 ; then
        rm -f $counter
        return 0
    fi

    # Never arm on a node whose bonded network has not once been observed carrying
    # traffic -- see BOND_REACHABLE_SEEN. This is what keeps a single-node cluster
    # behind an ICMP-filtering gateway, which has no answerable target at all, from
    # bouncing its slaves every holdoff period indefinitely.
    if [ ! -e "$BOND_REACHABLE_SEEN" ] ; then
        log_debug "network_bond_watchdog: bonded network has never been observed reachable, not arming"
        return 0
    fi

    # Require consecutive failures. The check pings one target per peer plus the
    # gateway, so on a multi-node cluster a lone dropped reply cannot decide
    # anything -- but with a single target, which is exactly the single-node case
    # above, one lost echo would otherwise be enough to bounce a healthy bond. At
    # the cron interval of 2 min this delays a real repair by about four minutes,
    # against the 14 hours the fault it exists for went unnoticed.
    fails=$(( $(cat $counter 2>/dev/null || echo 0) + 1 ))
    echo "$fails" > $counter
    if [ "$fails" -lt "${BOND_WATCHDOG_FAILS:-3}" ] ; then
        log_debug "network_bond_watchdog: bonded network unreachable, $fails of ${BOND_WATCHDOG_FAILS:-3} consecutive, not arming yet"
        return 0
    fi

    # Rate limit. A bounce briefly drops the link, so a fault this cannot fix must
    # not turn into a permanent flap.
    now=$(date +%s)
    if [ -r $stamp ] && [ $(( now - $(cat $stamp 2>/dev/null || echo 0) )) -lt ${BOND_WATCHDOG_HOLDOFF:-900} ] ; then
        return 0
    fi
    echo "$now" > $stamp
    rm -f $counter

    /usr/sbin/hex_log_event -e ETH00003W "interface=host,host=$HOSTNAME,category=network,service=bonding,action=bond_not_carrying_traffic"
    if network_bond_repair ; then
        /usr/sbin/hex_log_event -e ETH00004I "interface=host,host=$HOSTNAME,category=network,service=bonding,action=bond_recovered"
    fi
}
