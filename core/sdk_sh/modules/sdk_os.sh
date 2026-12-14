# CUBE SDK

# PROG must be set before sourcing this file
if [ -z "$PROG" ] ; then
    echo "Error: PROG not set" >&2
    exit 1
fi

# source dependencies
source "${SDK_DIR}/modules/os_cinder.sh"

COOKIE_FILE=/tmp/cookie.txt
LOGIN_PAGE=/tmp/login.html
EP_SNAPSHOT=/var/appliance-db/os_endpoint.snapshot
NEUTRON_AGENT_CACHE=/var/appliance-db/neutron_agent.list

os_get_image_oses()
{
    local img_json="$($HEX_SDK api_get_images_materials)"

    if [ "x$img_json" = "x" ] || [[ "$img_json" =~ "503" ]] ; then
        cat <<EOF
CentOS
Fedora
Ubuntu
Debian
Windows
Rocky
FreeBSD
CoreOS
Arch
Others
EOF
    else
        echo $img_json | jq -r ".data.oses | to_entries[] | \"\(.value)\""
    fi
}

# os_wsgi_conf_update <bind addr> [<tls cert> <tls key>]
#
# The certificate defaults to the appliance's own; config_keystone passes the operator's
# while cubesys.fqdn is set, for keystone's browser-facing :5443 listener.
os_wsgi_conf_update()
{
    local infs=$(ls /etc/httpd/conf.d/*-wsgi.conf.in)
    local addr=$1
    local cert=${2:-/var/www/certs/server.cert}
    local key=${3:-/var/www/certs/server.key}

    for inf in $infs ; do
        sed -e "s/@BIND_ADDR@/$addr:/" -e "s#@SSL_CERT@#$cert#" -e "s#@SSL_KEY@#$key#" \
            $inf > /etc/httpd/conf.d/$(basename $inf .in)
    done
}

os_get_horizon_sessionid()
{
    local horizon_host=https://$1
    local horizon_domain=$2
    local horizon_user=$3
    local horizon_password=$4

    rm -rf $COOKIE_FILE $LOGIN_PAGE

    #first curl to get the token on cookie file
    $CURL -k -c $COOKIE_FILE -b $COOKIE_FILE --output $LOGIN_PAGE -s "$horizon_host/horizon/auth/login/"

    horizon_region=`cat $LOGIN_PAGE | grep id_region | awk '{print $4}' | awk -F '"' '{print $2}'`
    token=`cat $COOKIE_FILE | grep csrftoken | sed 's/^.*csrftoken\s*//'`

    data="username=$horizon_user&password=$horizon_password&region=$horizon_region&domain=$horizon_domain&csrfmiddlewaretoken=$token"

    #now we can authenticate
    $CURL -k -c $COOKIE_FILE -b $COOKIE_FILE --output /dev/null -s -d "$data" --referer "$horizon_host/horizon/" "$horizon_host/horizon/auth/login/"

    #verify the presence of sessionid
    sessionid=`cat $COOKIE_FILE | grep sessionid | sed 's/^.*sessionid\s*//'`
    echo -n $sessionid
}

os_list_domain_basic()
{
    $OPENSTACK domain list -f value -c Name | grep -v 'heat'
}

os_list_domain()
{
    echo -n $($OPENSTACK domain list -f value -c Name | grep -v 'heat' | tr '\n' ',' | head -c -1)
}

os_list_project_by_domain_basic()
{
    local domain=$1
    $OPENSTACK project list --domain $domain -f value -c Name | grep -v 'service'
}

os_list_project_by_domain()
{
    local domain=$1
    echo -n $($OPENSTACK project list --domain $domain -f value -c Name | grep -v 'service' |  tr '\n' ',' | head -c -1)
}

os_list_local_user_by_domain_project()
{
    local domain=$1
    local tenant=$2
    $OPENSTACK user list -f value -c Name --domain $domain --project $tenant | grep -v "(IAM)\|$RESERVED_USERS"
}

os_user_list()
{
    $OPENSTACK user list -f value -c Name | grep -v "(IAM)\|$RESERVED_USERS"
}

os_get_user_id_by_name()
{
    local user=$1
    echo -n $($OPENSTACK user show $user -f value -c id)
}

os_get_project_id_by_name()
{
    local tenant=$1
    echo -n $($OPENSTACK project show $tenant -f value -c id)
}

os_get_instance_id_by_tenant_and_name()
{
    local tenant=$1
    local instance=$2
    local tenant_id=$(os_get_project_id_by_name $tenant)
    echo -n $(nova list --tenant $tenant_id --fields id,name | grep " $instance " | awk '{print $2}')
}

os_get_instance_name_by_id()
{
    local instance_id=$1
    local status=${2:-ACTIVE}
    $OPENSTACK server list --all-projects --status $status -f json -c ID -c Name | jq --arg instance_id "$instance_id" '.[] | select(.ID==$instance_id)' | jq -r .Name | tr -d '\n'
}

os_get_instance_by_node()
{
    local node=${1:-$HOSTNAME}
    local status=${2:-ACTIVE}
    $OPENSTACK server list --all-projects --status $status --long -f json | jq --arg node "$node" '.[] | select(.Host==$node)' | jq -r .Name
}

os_get_instance_list_by_node()
{
    local node=${1:-$HOSTNAME}
    local status=${2:-ACTIVE}
    $OPENSTACK server list --all-projects --status $status --host $node
}

os_get_instance_count_by_cluster()
{
    for node in $(cubectl node list -r compute -j | jq -r .[].hostname) ; do
        echo "${node}(`os_get_instance_by_node $node | wc -l`)"
    done
}

os_get_instance_name_by_port_id()
{
    local port_id=$1
    local status=${2:-ACTIVE}
    local device_id=$($OPENSTACK port show $port_id -f json | jq -r .device_id | tr -d '\n')
    os_get_instance_name_by_id $device_id $status
}

os_get_auth_url_by_ep_type()
{
    local type=$1
    cat $EP_SNAPSHOT | grep "identity.*$type" | awk '{print $5}' | tr -d '\n'
}

os_get_region()
{
    cat $EP_SNAPSHOT | grep "identity.*public" | awk '{print $2}' | tr -d '\n'
}

os_list_public_net_by_domain()
{
    local domain=$1
    $OPENSTACK network list --external --project-domain $domain -f value -c Name
}

os_list_public_share_net_by_domain()
{
    local domain=$1
    [ -z "$domain" ] || local ARG_DOMAIN="--project-domain $domain"
    $OPENSTACK network list --external $ARG_DOMAIN --share -f value -c Name
}

os_list_private_net_by_domain_project()
{
    local domain=$1
    local tenant=$2
    $OPENSTACK network list --internal --project-domain $domain --project $tenant -f value -c Name
}

os_list_router_by_domain_project()
{
    local domain=$1
    local tenant=$2
    $OPENSTACK router list --project-domain $domain --project $tenant -f value -c Name
}

os_list_flavor()
{
    if [ "$VERBOSE" == "1" ] ; then
        $OPENSTACK flavor list --public -f value -c Name -c VCPUs -c RAM -c Disk | awk '{print "name: "$1", cpu: "$4", mem: "$2"mb, disk: "$3"gb"}'
    else
        $OPENSTACK flavor list --public -f value -c Name
    fi
}

os_list_image()
{
    $OPENSTACK image list -f value -c Name | sort | uniq
}

os_list_keypair_by_user()
{
    local domain=$1
    local tenant=$2
    local user=$3
    local pass=$4

    export OS_USERNAME=$user
    export OS_PASSWORD=$pass
    export OS_PROJECT_NAME=$tenant
    export OS_USER_DOMAIN_NAME=$domain
    export OS_PROJECT_DOMAIN_NAME=$domain
    $OPENSTACK keypair list -f value -c Name
}

os_create_keypair_by_user()
{
    local domain=$1
    local tenant=$2
    local user=$3
    local pass=$4
    local name=$5

    export OS_USERNAME=$user
    export OS_PASSWORD=$pass
    export OS_PROJECT_NAME=$tenant
    export OS_USER_DOMAIN_NAME=$domain
    export OS_PROJECT_DOMAIN_NAME=$domain
    $OPENSTACK keypair create $name
}

os_list_sg_by_domain_project()
{
    local domain=$1
    local tenant=$2
    $OPENSTACK security group list --project-domain $domain --project $tenant -f value -c Name
}

os_get_network_id_by_domain_project_network()
{
    local domain=$1
    local tenant=$2
    local network=$3
    $OPENSTACK network list --project-domain $domain --project $tenant -f value -c ID -c Name | grep $network | awk '{print $1}' | tr -d '\n'
}

os_get_subnet_id_by_domain_project_network()
{
    local domain=$1
    local tenant=$2
    local network=$3
    $OPENSTACK network show $network -f json | jq -r .subnets[0] | tr -d '\n'
}

os_get_router_id_by_domain_project_router()
{
    local domain=$1
    local tenant=$2
    local router=$3
    $OPENSTACK router list --project-domain $domain --project $tenant -f value -c ID -c Name | grep $router | awk '{print $1}' | tr -d '\n'
}

# Delete the neutron agents of host $1, only those of binary $2 when it is given. Without $2
# every agent of the host goes, which is what a node removal needs: a list of binary names
# goes stale, as networking-ovn-metadata-agent did when it became neutron-ovn-metadata-agent.
os_neutron_agent_remove()
{
    local host=$1
    local binary=${2:-}
    local ids id
    ids=$($OPENSTACK network agent list --host $host ${binary:+--binary $binary} -f value -c ID) || return 1
    for id in $ids ; do
        $OPENSTACK network agent delete $id || return 1
        echo "deleted neutron agent $id of $host"
    done
}

# neutron-server is a uWSGI master whose children are the API workers; the ini's processes
# is the worker count, and api_workers in neutron.conf still sizes the RPC workers
os_neutron_worker_scale()
{
    is_control_node || return 0

    local master=$(systemctl show -p MainPID --value neutron-server)
    [ "${master:-0}" -gt 0 ] || return 0

    for CPU in $(for P in $(pgrep -P $master) ; do ps --no-headers -p $P -o %cpu 2>/dev/null ; done) ; do
        if [ -n $CPU -a ${CPU%.*} -ge 90 ] ; then
            eval $(grep api_workers /etc/neutron/neutron.conf | sed "s/ //g")
            local TH=$(echo "$(cat /proc/cpuinfo | grep processor | wc -l) / 2" | bc)
            if [ $((api_workers++)) -le $TH ] ; then
                sed -i "s/^api_workers.*/api_workers = $api_workers/" /etc/neutron/neutron.conf
                sed -i "s/^processes = .*/processes = $api_workers/" /etc/neutron/neutron-api-uwsgi.ini
                systemctl restart neutron-server
                break
            fi
        fi
    done
}

_os_instance_ha_helper()
{
    local srv_lst=$($OPENSTACK server list --long --all-projects -f json)
    for ID in $(echo $srv_lst | jq -r .[].ID) ; do
        local cur_status=$(echo $srv_lst | jq -r ".[] | select(.ID == \"${ID}\").\"Status\"")
        local cur_host=$(echo $srv_lst | jq -r ".[] | select(.ID == \"${ID}\").Host")
        if [ "x$cur_host" = "x$down_host" ] ; then
            if [ "x$cur_status" = "xERROR" ] ; then
                timeout $SRVSTO $HEX_SDK os_nova_instance_reset $ID
                influx_event "${query},detail=\"os_nova_instance_reset $ID\""
            fi
            influx_event "${query},detail=\"nova evacuate $ID\""
            timeout $SRVTO nova evacuate $ID
        else
            if [ "x$cur_status" = "xERROR" -o "x$cur_status" = "xREBUILD" ] ; then
                influx_event "${query},detail=\"os_nova_instance_reset $ID\""
                timeout $SRVSTO $HEX_SDK os_nova_instance_reset $ID
                influx_event "${query},detail=\"os_nova_instance_hardreboot $ID\""
                timeout $SRVSTO $HEX_SDK os_nova_instance_hardreboot $ID
            fi
        fi
    done
}

os_instance_ha_helper()
{
    # Do not intervene bootstrap processes
    [ -e /run/cube_commit_done ] >/dev/null 2>&1 || return 0

    # Proceed only when instance_ha is enabled
    $OPENSTACK segment list -f value -c is_enabled | grep -q -i true || return 0

    # Fail over Ceph dashboard which doesn't work automatically with new active ceph-mgr
    # SDK auto repair cannot help because when inst-ha takes place, not all nodes complete bootstrap
    local active=$($CEPH mgr stat -f json | jq -r .active_name)
    # the dashboard listens on the active mgr's management address only (ceph_dashboard_bind)
    local addr=$(echo "$CUBE_NODE_CONTROL_JSON" | jq -r --arg h "$active" '.[] | select(.hostname == $h) | .ip.management')
    if ! timeout $SRVSTO curl -I -k https://${addr}:7442/ceph/ 2>/dev/null | grep -q "200 OK" ; then
        $CEPH mgr module disable dashboard
        $CEPH mgr module enable dashboard
    fi
    mountpoint -- $CEPHFS_STORE_DIR  | grep -q "is a mountpoint" || cmd "$HEX_SDK ceph_mount_cephfs"

    local new_notify=$($OPENSTACK notification list -f value | grep COMPUTE_HOST | head -1)
    local old_notify=$(_event_records health 1 component=instanceha | jq -r '.[].detail')
    local notify_id=$(echo $new_notify | cut -d" " -f1)
    local query="insert health,component=instanceha,node=$HOSTNAME,code=0 description=\"checking\""
    [ "x$old_notify" = "x$new_notify" ] || influx_event "${query},log=\"$($OPENSTACK notification show ${notify_id:-NOID} -f json)\",detail=\"$new_notify\""
    if echo $new_notify | grep -q -e "failed COMPUTE_HOST" ; then
        query="insert health,component=instanceha,node=$HOSTNAME,code=1 description=\"fixing\""
        _os_instance_ha_helper  # reset instances in error state
        _os_instance_ha_helper  # reset instances in error state (2nd time if necessary)
    fi
}

os_get_network_id_by_tenant_and_name()
{
    local tenant=$1
    local network=$2
    local tenant_id=$(os_get_project_id_by_name $tenant)
    echo -n $($OPENSTACK network list --project $tenant_id -c ID -c Name | grep " $network " | awk '{print $2}')
}

os_list_network_by_project_basic()
{
    local tenant=$1
    local tid=$(os_get_project_id_by_name $tenant)
    $OPENSTACK network list --project $tid -f value -c Name | grep -v 'lb-mgmt-net\|manila_service_network'
}

os_get_network_alloc_pools_by_tenant_and_name()
{
    local tenant=$1
    local network=$2
    local tid=$(os_get_project_id_by_name $tenant)
    local subnet_id=$($OPENSTACK network list --project $tid -c Name -c Subnets | grep " $network " | awk '{print $4}')
    if [ -z "$subnet_id" ] ; then
        # shared network created in admin project
        subnet_id=$($OPENSTACK network list -c Name -c Subnets | grep " $network " | awk '{print $4}')
    fi
    if [ -n "$subnet_id" ] ; then
        $OPENSTACK subnet show $subnet_id | awk '/ allocation_pools /{print $4}' | tr -d '\n'
    fi
}

os_list_provider_network_basic()
{
    $OPENSTACK network list --provider-physical-network provider -f value -c Name
}

os_list_router_by_project_basic()
{
    local tenant=$1
    local tid=$(os_get_project_id_by_name $tenant)
    $OPENSTACK router list --project $tid -f value -c Name
}

os_list_loadbalancer_by_project_basic()
{
    local tenant=$1
    local tid=$(os_get_project_id_by_name $tenant)
    $OPENSTACK loadbalancer list --project $tid -f value -c name
}

# The settable network attributes, spelled out rather than scraped out of
# `--help`. This used to be `neutron net-update --help`, which offered exactly
# these six; `openstack network set` offers twenty-two, but most of them are
# valueless flags (--enable, --share, --external) or take structured arguments
# (--tag, --extra-property, --provider-*) that do not fit the "pick a type, type a
# value" contract os_neutron_network_update and cli_iaas_network.cpp share. Keeping
# the list at what worked before is a like-for-like port; widening it is a separate
# decision.
os_neutron_network_opt_list()
{
    echo "name
description
qos-policy
no-qos-policy
dns-domain
no-dns-domain"
}

os_neutron_network_update()
{
    local tenant=$1
    local network=$2
    local type=$3
    local value=$4
    local nid=$(os_get_network_id_by_tenant_and_name $tenant $network)

    if [ "$type" == "no-dns-domain" ] ; then
        # `openstack network set --dns-domain ""` is a no-op -- osc drops empty
        # string values before it builds the request -- so clearing has to go
        # through the generic attribute setter, which sends what it is given.
        $OPENSTACK network set --extra-property type=str,name=dns_domain,value= $nid
    elif [ "${type#no-}" != "$type" ] ; then
        # --no-qos-policy and friends take no value; cli_iaas_network.cpp passes an
        # empty one for them.
        $OPENSTACK network set --$type $nid
    else
        # quoted: a description is the one value here that legitimately has spaces
        # in it, and unquoted it used to reach the CLI as several arguments.
        $OPENSTACK network set --$type "$value" $nid
    fi

    if [ "$type" == "dns-domain" ]; then
        local subnet_ids=$($OPENSTACK subnet list --network $nid -f value -c ID)
        for subnet_id in $subnet_ids; do
            $OPENSTACK subnet set --dns-publish-fixed-ip $subnet_id
        done
    fi
}

os_neutron_network_show()
{
    local tenant=$1
    local network=$2
    local nid=$(os_get_network_id_by_tenant_and_name $tenant $network)
    $OPENSTACK network show $nid
}

# The network quotas `openstack quota set` can set, spelled out because its
# `--help` mixes compute, volume and network options behind identical
# "New value for the X quota" descriptions -- there is nothing to filter on. This
# used to be scraped from `neutron quota-update --help`, which also offered
# vip/pool/member/health-monitor/loadbalancer/listener: neutron-lbaas quotas that
# have not existed since Train. Nine live names replace fourteen mostly dead ones.
# Note these are the *flag* names, which differ from the resource names
# `openstack quota show --network` prints (subnetpools vs subnet_pools).
os_neutron_quota_list()
{
    echo "networks
subnets
ports
routers
floating-ips
secgroups
secgroup-rules
rbac-policies
subnetpools"
}

os_neutron_quota_update()
{
    local tenant=$1
    local type=$2
    local value=$3
    local tid=$(os_get_project_id_by_name $tenant)
    # --force explicitly: osc currently defaults to it for network quotas but warns
    # that the default will flip, and `neutron quota-update` always forced.
    $OPENSTACK quota set --force --$type $value $tid
}

os_neutron_quota_show()
{
    local tenant=$1
    local tid=$(os_get_project_id_by_name $tenant)
    $OPENSTACK quota show --network $tid
}

os_neutron_agent_cache_renew()
{
    $OPENSTACK network agent list 2>/dev/null > $NEUTRON_AGENT_CACHE
}

os_neutron_agent_list()
{
    local output=""

    if [ -f "$NEUTRON_AGENT_CACHE" ] ; then
        local stats=$(cat $NEUTRON_AGENT_CACHE | grep ovn)
        if [ -z "$stats" ] ; then
            echo "{}"
            return
        fi
    else
        echo "{}"
        return
    fi

    while IFS= read -r line ; do
        local id=$(echo $line | awk -F'|' '{print $2}' | awk '{$1=$1;print}')
        local agent_type=$(echo $line | awk -F'|' '{print $3}' | awk '{$1=$1;print}')
        local host=$(echo $line | awk -F'|' '{print $4}' | awk '{$1=$1;print}')
        local alive=$(echo $line | awk -F'|' '{print $6}' | awk '{$1=$1;print}')
        if [ "$alive" == ":-)" ] ; then
            alive="true"
        else
            alive="false"
        fi
        local admin_state_up=$(echo $line | awk -F'|' '{print $7}' | awk '{$1=$1;print}')
        if [ "$state" == "UP" ] ; then
            admin_state_up="true"
        else
            admin_state_up="false"
        fi
        local binary=$(echo $line | awk -F'|' '{print $8}' | awk '{$1=$1;print}')
        local item="\"$id\": { \"binary\": \"$binary\", \"host\": \"$host\", \"start_flag\": true, \"agent_type\": \"$agent_type\", \"id\": \"$id\", \"alive\": $alive, \"admin_state_up\": $admin_state_up }"
        if [ -z "$output" ] ; then
            output="$item"
        else
            output="$output,$item"
        fi
    done <<< "$(cat $NEUTRON_AGENT_CACHE | grep ovn)"

    echo "{ $output }"
}

os_neutron_router_vpn_status()
{
    local rid=$1

    ip netns exec qvpn-$rid neutron-vpn-netns-wrapper --mount_paths=/etc:/var/lib/neutron/ipsec/$rid/etc,/var/run:/var/lib/neutron/ipsec/$rid/var/run --rootwrap_config=/etc/neutron/rootwrap.conf --cmd=ipsec,whack,--status,--rundir,/var/run
}

os_get_router_id_by_tenant_and_name()
{
    local tenant=$1
    local name=$2
    echo -n $($OPENSTACK router list --project $tenant -f value -c ID -c Name | grep $name | awk '{print $1}')
}

os_set_router_ext_gateway()
{
    local tenant=$1
    local router=$2
    local ipaddr=$3
    local router_id=$(os_get_router_id_by_tenant_and_name $tenant $router)
    local gateway_info=$($OPENSTACK router show $router -f json | jq .external_gateway_info)
    local ext_net_id=$(echo $gateway_info | jq -r ".network_id")
    local sub_net_id=$(echo $gateway_info | jq -r ".external_fixed_ips[0].subnet_id")
    $OPENSTACK router set --external-gateway $ext_net_id \
        --fixed-ip subnet=$sub_net_id,ip-address=$ipaddr $router_id > /dev/null 2>&1
}

os_remove_floating_ip()
{
    local instance=$1
    local ipaddr=$2
    $OPENSTACK server remove floating ip $instance $ipaddr
    $OPENSTACK floating ip delete $ipaddr
}

os_del_all_tenant_fip()
{
    readarray map_array <<<"$($OPENSTACK server list --all-projects -c ID -c Networks -f value)"
    declare -p map_array > /dev/null
    for map_entry in "${map_array[@]}" ; do
        local instance_id=$(echo $map_entry | awk '{print $1}')
        local networks=$(echo $map_entry | awk '{for (i = 2 ; i <= NF ; i++) printf $i}')
        IFS=';' read -a net_array <<<"$networks"
        declare -p net_array > /dev/null
        for net_entry in "${net_array[@]}" ; do
            IFS=',' read -a fip_array <<<"$net_entry"
            declare -p fip_array > /dev/null
            for i in "${!fip_array[@]}" ; do
                if (( $i > 0 )) ; then
                    os_remove_floating_ip $instance_id ${fip_array[$i]}
                fi
            done
        done
    done
}

os_cinder_quota_list()
{
    cinder help quota-update 2>/dev/null | grep "^  --" | awk -F'--' '{print $2}' | awk '{print $1}' | grep -v "skip-validation"
}

os_cinder_quota_update()
{
    local tenant=$1
    local type=$2
    local value=$3
    local tid=$(os_get_project_id_by_name $tenant)
    cinder quota-update --$type $value $tid 2>/dev/null
}

os_cinder_quota_show()
{
    local tenant=$1
    local tid=$(os_get_project_id_by_name $tenant)
    cinder quota-show $tid 2>/dev/null
}

os_list_volume_by_tenant_basic()
{
    local tenant=$1

    if [ -n "$tenant" ] ; then
        local tid=$(os_get_project_id_by_name $tenant 2>/dev/null)
        local proj_flag="--project $tid"
    else
        local proj_flag="--all-projects"
    fi

    if [ "$VERBOSE" == "1" ] ; then
        local vols=$($OPENSTACK volume list $proj_flag -f json)
        local ins=$($OPENSTACK server list $proj_flag -f value -c ID -c Name)
        local idx=0
        for vid in $(echo $vols | jq -r .[].ID) ; do
            local status=$(echo $vols | jq -r --argjson i $idx '.[$i].Status')
            local size=$(echo $vols | jq -r --argjson i $idx '.[$i].Size')
            printf "volume: %s, status: %s, size: %sGB" $vid $status $size
            if [ "$status" == "in-use" ] ; then
                local device=$(echo $vols | jq -r --argjson i $idx '.[$i]."Attached to"[0].device')
                local srv_id=$(echo $vols | jq -r --argjson i $idx '.[$i]."Attached to"[0].server_id')
                local host=$(echo "$ins" | grep $srv_id | awk '{print $2}')
                printf ", attach: %s on %s" $device $host
            fi
            printf "\n"
            idx=$(( idx + 1 ))
        done
    else
        $OPENSTACK volume list $proj_flag -f value -c ID
    fi
}

# params:
# $1: volume meta file
# $*: volume id space separated list (required)
os_export_volume()
{
    local vol_meta_file=$1
    shift

    local vol_ids=$*

    [ -z "$vol_ids" ] && Error "no volume is given"

    readarray -t vol_array <<<"$vol_ids "
    declare -p vol_array > /dev/null
    for vol_id in ${vol_array[@]} ; do
        local vol_temp=$(MakeTemp)
        # one row per line for the REPLACE parsing below
        /usr/bin/mariadb-dump --no-create-db --no-create-info --skip-extended-insert --replace cinder volumes -w"id='$vol_id'" > $vol_temp

        local user_id=$(cat $vol_temp | grep REPLACE | awk -F',' '{print $7}' | sed "s/'//g")
        local proj_id=$(cat $vol_temp | grep REPLACE | awk -F',' '{print $8}' | sed "s/'//g")
        local host=$(cat $vol_temp | grep REPLACE | awk -F',' '{print $9}' | sed "s/'//g")
        local type_id=$(cat $vol_temp | grep REPLACE | awk -F',' '{print $22}' | sed "s/'//g")
        local service_uuid=$(cat $vol_temp | grep REPLACE | awk -F',' '{print $38}' | sed "s/'//g")
        cat $vol_temp | sed -e "s/${user_id}/%user_id%/g" -e "s/${proj_id}/%proj_id%/g" -e "s/${host}/%host%/g" -e "s/${type_id}/%type_id%/g" \
                            -e "s/${service_uuid}/%service_uuid%/g" -e "s/in-use/available/g" -e "s/attached/detached/g" >> $vol_meta_file
        /usr/bin/mariadb-dump --no-create-db --no-create-info --replace \
                           cinder volume_admin_metadata volume_glance_metadata volume_metadata -w"volume_id='$vol_id'" >> $vol_meta_file
    done
}

# params:
# $1: user name (required)
# $2: project name (required)
# $2: host (required)
# $3: volume meta file (required)
os_import_volume()
{
    local user_id=$(os_get_user_id_by_name $1)
    local proj_id=$(os_get_project_id_by_name $2)
    local host=$3
    local type_id=$($OPENSTACK volume type show $4 | awk '/ id /{print $4}')
    # the live service that owns $host: every external storage adds a row, and deleted ones stay
    local service_uuid=$(/usr/bin/mariadb -u root -D cinder -N -B -e "select uuid from services where topic = 'cinder-volume' and host = '${host%%#*}' and deleted = 0")
    local vol_meta_file=$5
    local vol_sql_file=$(MakeTemp)

    if [ -z "$user_id" -o -z "$proj_id" -o -z "$type_id" ] ; then
        echo "os_import_volume: user $1, project $2 or volume type $4 not found" >&2
        return 1
    fi
    if [ $(echo "$service_uuid" | grep -c .) -ne 1 ] ; then
        echo "os_import_volume: expected one live cinder-volume service on ${host%%#*}, found $(echo "$service_uuid" | grep -c .)" >&2
        return 1
    fi
    if ! sed -e "s/%user_id%/${user_id}/g" -e "s/%proj_id%/${proj_id}/g" -e "s/%host%/${host}/g" -e "s/%type_id%/${type_id}/g" -e "s/%service_uuid%/${service_uuid}/g" $vol_meta_file > $vol_sql_file || [ ! -s $vol_sql_file ] ; then
        echo "os_import_volume: could not render $vol_meta_file" >&2
        return 1
    fi
    mariadb cinder < $vol_sql_file
}

os_imported_volume_delete()
{
    local volume_id=$1

    /usr/bin/mariadb -u root -D cinder -e "delete from volume_admin_metadata where volume_id='$volume_id'"
    /usr/bin/mariadb -u root -D cinder -e "delete from volume_glance_metadata where volume_id='$volume_id'"
    /usr/bin/mariadb -u root -D cinder -e "delete from volume_attachment where volume_id='$volume_id'"
    /usr/bin/mariadb -u root -D cinder -e "delete from volumes where id='$volume_id'"
}

os_volume_meta_sync()
{
    local host=$1
    local pass=$2
    local vol_id=$3
    local vol_info=$($OPENSTACK volume show $vol_id --format json)
    local user_id=$(echo "$vol_info" | jq -r ".user_id")
    local proj_id=$(echo "$vol_info" | jq -r ".\"os-vol-tenant-attr:tenant_id\"")
    local user=$($OPENSTACK user list -f value | grep "$user_id " | awk '{print $2}')
    local proj=$($OPENSTACK project list -f value | grep "$proj_id " | awk '{print $2}')
    if [ -n "$host" -a -n "$pass" -a -n "$vol_id" -a -n "$user" -a -n "$proj" ] ; then
        local vol_meta_file=$(MakeTemp)
        os_export_volume $vol_meta_file $vol_id
        if ! sshpass -p "$pass" scp $vol_meta_file root@$host:/tmp 2>/dev/null ; then
            echo "faided to copy volume metadata to $host. make sure password is correct"
            return 2
        fi
        local out
        if ! out=$(sshpass -p "$pass" ssh root@$host $HEX_SDK os_import_volume $user $proj "cube@ceph#ceph" "CubeStorage" $vol_meta_file 2>&1) ; then
            echo "faided to import volume meta on $host: $out"
            return 3
        fi
        sshpass -p "$pass" ssh root@$host rm -f $vol_meta_file 2>/dev/null
    else
        echo "usage: os_volume_meta_sync <host> <pass> <vol_id>"
        return 1
    fi
}

os_image_list()
{
    local projects=$($OPENSTACK project list --domain default -f value | grep -v service)
    local images=$($OPENSTACK image list --long -f json)

    local o="{"
    for id in $(echo "$projects" | awk '{print $1}') ; do
        local name=$(echo "$projects" | grep $id | awk '{print $2}')
        local list=$(echo $images | jq --arg ID "$id" '[ .[] | select( .Project == $ID ) ]')
        o="$o \"$name\": $list,"
    done
    o="$o \"service\": []}"
    echo "$o" | jq -c .
}

os_image_delete()
{
    $OPENSTACK image delete $1
}

os_image_import_with_attrs()
{
    local type=$1
    local dir=$2
    local file=$3
    local name=$4
    local domain=${5:-default}
    local tenant=${6:-admin}
    local pool=${7:-glance-images}
    local visibility=${8:-public}
    local flags="--os-project-domain-name $domain --os-project-name $tenant --visibility $visibility"

    os_image_import "$dir" "$file" "$name" "$flags" "$pool"
}

_os_image_distro_ver()
{
    local img=${1:-NOSUCHIMAGE}
    local distro=other
    local ver=

    if echo $img | grep -q -i -e rancher-cluster-image -e amphora -e manila ; then
        ver=$(echo ${img%.*} | cut -d "_" -f2)
    else
        for d in centos ubuntu windows debian rocky fedora freebsd coreos arch ; do
            if echo $img | grep -q -i "$d" ; then
                distro=$d
                ver=$(echo ${img%.*} | cut -d "_" -f2)
                break
            fi
        done
    fi

    echo "${distro}:${ver}"
}

# The RBD pool behind a Cinder backend pool (<host>@<backend>#<pool>) when that
# backend is a pool of this cluster's Ceph -- built-in, node group or device tier,
# all of which config_cinder.cpp puts under backend host "cube". Prints nothing for
# an external backend. The built-in backend is called ceph but lives in
# cinder-volumes; every other one is named after its pool.
_os_image_import_rbd_pool()
{
    local backend_pool=$1
    local backend=${backend_pool#*@}
    backend=${backend%%#*}

    [ "${backend_pool%%@*}" = "cube" ] || return 0
    if [ "$backend" = "ceph" ] ; then
        echo $BUILTIN_BACKPOOL
    else
        echo $backend
    fi
}

os_image_import()
{
    # params:
    # $1: file dir (required)
    # $2: file name  (required)
    # $3: image name (required)
    # $4: flags
    # $5: pool: glance-images: from Bigstack, cinder-volumes: from another hypervisor
    # $6: volume_type: destination
    # $7: _distro: OS distro
    # $8: properties: image properties
    local dir=$1
    local file=$2
    local name=$3
    local flags=${4:---os-project-domain-name default --os-project-name admin --visibility public}
    local pool=${5:-glance-images}
    local volume_type=${6:-CubeStorage}
    local _distro=${7:-linux}
    local properties=${8:---property hw_disk_bus=scsi --property hw_scsi_model=virtio-scsi --property hw_machine_type=q35 --property hw_video_model=vga}

    # prevent duplicated importing; a marker older than 2h is a leak from a
    # killed import (only the success/quota paths remove it) -- sweep the leak
    # so a retry of this same import is not blocked forever
    local mf_importing="/run/${FUNCNAME[0]}_${file}_${name}_${pool}"
    cmd find $mf_importing -mmin +120 -delete >/dev/null 2>&1
    if  cmd -v ls $mf_importing | grep -q "|0|" ; then
        Error "Image is being imported. If this is not the case, remove $mf_importing on all nodes"
    else
        touch $mf_importing
    fi

    # process inputs
    local distro=$(echo $_distro | tr "[A-Z]" "[a-z]")

    properties+=" --property hw_qemu_guest_agent=yes --property os_require_quiesce=yes"
    properties+=" --property hw_input_bus=virtio"
    # one vNIC queue per vCPU (nova default is a single queue)
    properties+=" --property hw_vif_multiqueue_enabled=true"
    properties+=" --property os_distro=$distro"
    if [ "x$distro" = "xwindows" ] ; then
        properties+=" --property os_type=windows"
    else
        properties+=" --property os_type=linux"
    fi
    local distro_ver=$(_os_image_distro_ver $file)
    local user=$(echo $distro_ver | cut -d ":" -f1)
    local ver=$(echo $distro_ver | cut -d ":" -f2)
    properties+=" --property os_admin_user=$distro"
    properties+=" --property os_version=$ver"
    local proj_name=$(echo $flags | grep -o "[-][-]os-project-name .*" | cut -d" " -f2)
    local visibility=$(echo $flags | grep -o "[-][-]visibility .*" | cut -d" " -f2)
    local domain=$(echo $flags | grep -o "[-][-]os-project-domain-name .*" | cut -d" " -f2)

    # convert the image file
    local IMG="$dir/$file"
    if [[ $(qemu-img info "$IMG" | grep "file format") =~ raw ]] ; then
        local img_name=$IMG
    else
        local img_siz=$(qemu-img info "$IMG" | grep "^virtual size: " | grep -o "(.*bytes)" | grep -Eo "[0-9]+")
        local tmp_free=$(df /tmp | awk 'NR==2 {print $4}')
        local spc_free=$(df "$dir" | awk 'NR==2 {print $4}')

        if [ $tmp_free -gt $((img_siz / 1024)) ] ; then
            local img_raw=$(mktemp -u "/tmp/${file##*/}_XXXX.raw")
        elif mount | grep $dir | grep -q 'ro,' ; then
            local img_raw=$(mktemp -u "$CEPHFS_GLANCE_DIR/${file##*/}_XXXX.raw")
        elif [ $spc_free -gt $((img_siz / 1024)) ] ; then
            local img_raw=$(mktemp -u "$dir/${file##*/}_XXXX.raw")
        else
            local img_raw=$(mktemp -u "$CEPHFS_GLANCE_DIR/${file##*/}_XXXX.raw")
        fi

        echo "[$(date +"%T")] Converting image to RAW format ... "
        if [ "x$pool" = "xglance-images" ] ; then
            if ! qemu-img convert -p -O raw "$IMG" "$img_raw" ; then
                rm -f "$img_raw"
                cmd rm -f $mf_importing
                echo "[$(date +"%T")] Failed to convert $file"
                return 1
            fi
            if [[ $file =~ efi ]] ; then
                properties+=" --property hw_firmware_type=uefi --property os_secure_boot=optional"
            else
                properties+=" --property hw_firmware_type=bios"
            fi
        else
            local gigabytes_json=$($OPENSTACK quota show --volume --usage ${proj_name:-admin} -f json | jq -r ".[] | select(.Resource==\"gigabytes\")")
            local limit=$(echo $gigabytes_json | jq -r ".Limit")
            local used=$(echo $gigabytes_json | jq -r ".\"In Use\"")
            local free=$(($limit - $used))
            if [ $limit -gt 0 ] ; then # limit=-1 means unlimited
                if [ $free -le $((img_siz / 1024 / 1024 / 1024)) ] ; then
                    cmd rm -f $mf_importing
                    Error "${proj_name:-admin} quota's free volume space $free(GB) is less then needed $((img_siz / 1024 / 1024 / 1024))(GB)"
                fi
            fi
            local volumes_json=$($OPENSTACK quota show --volume --usage ${proj_name:-admin} -f json | jq -r ".[] | select(.Resource==\"volumes\")")
            limit=$(echo $volumes_json | jq -r ".Limit")
            used=$(echo $volumes_json | jq -r ".\"In Use\"")
            if [ $limit -gt 0 ] ; then # limit=-1 means unlimited
                if [ $used -ge $limit ] ; then
                    cmd rm -f $mf_importing
                    Error "${proj_name:-admin} quota's volume ${used}/${limit} (used/limit)"
                fi
            fi
            local img_dir=$(dirname $img_raw)
            # virt-v2v's firstboot reboots a Windows guest until every injected driver
            # installs, and Windows Server rejects smbus.inf: a virtio-win with smbus or an
            # ISO in it (e.g. an ISO mounted over /usr/share/virtio-win) loops the guest forever (#560)
            local virtio_win=${VIRTIO_WIN:-/usr/share/virtio-win}
            local v2v_env=() virtio_win_tmp=
            if [ -d "$virtio_win" ] && [ -n "$(find -L "$virtio_win" -iname '*smbus*' -o -iname '*.iso' | head -1)" ] ; then
                virtio_win_tmp=$(mktemp -d /tmp/virtio-win_XXXX)
                if [ ! -d "$virtio_win_tmp" ] || ! cp -rs "$(readlink -f "$virtio_win")/." $virtio_win_tmp/ ; then
                    [ -d "$virtio_win_tmp" ] && rm -rf $virtio_win_tmp
                    cmd rm -f $mf_importing
                    Error "Failed to prepare $virtio_win without smbus for virt-v2v"
                fi
                find $virtio_win_tmp \( -iname '*smbus*' -o -iname '*.iso' \) -prune -exec rm -rf {} +
                v2v_env=("VIRTIO_WIN=$virtio_win_tmp")
                echo "[$(date +"%T")] Leaving smbus and ISOs in $virtio_win out of the conversion"
            fi
            env "${v2v_env[@]}" virt-v2v -i disk $IMG -o local -of raw -os $img_dir --parallel 4 2>/dev/null
            [ -n "$virtio_win_tmp" ] && rm -rf $virtio_win_tmp
            if [ -e ${img_dir}/${file%.*}*.xml ] ; then
                mv -f ${img_dir}/${file%.*}*-* $img_raw
                if grep -i "os firmware" ${img_dir}/${file%.*}*.xml 2>/dev/null | grep -q -i efi ; then
                    properties+=" --property hw_firmware_type=uefi --property os_secure_boot=optional"
                else
                    properties+=" --property hw_firmware_type=bios"
                fi
                # RHEL's virt-v2v has no --block-driver: viostor (virtio-blk) is the
                # only storage driver it makes boot-critical in a Windows guest, so on
                # a virtio-scsi bus the guest cannot find its boot disk
                if [ "x$distro" = "xwindows" ] ; then
                    properties=${properties//--property hw_disk_bus=scsi/--property hw_disk_bus=virtio}
                fi
                rm -f ${img_dir}/${file%.*}*.xml
            else
                qemu-img convert -p -O raw "$IMG" "$img_raw" 2>/dev/null
            fi
        fi
        local img_name=$img_raw
    fi

    # import the image
    $OPENSTACK role add --user admin_cli --project ${proj_name:-admin} admin
    echo "[$(date +"%T")] Importing image $name ..."
    local backend=""
    local img_id=""
    if [ "x$pool" = "xglance-images" ] ; then
        backend=$(os_cinder_get_volume_backend_host_by_volume_type "$volume_type" | jq -r ".[0]")
        img_id=$(uuidgen)
        if ! glance --os-project-domain-name ${domain:-default} --os-project-name admin image-create --disk-format raw --container-format bare --visibility ${visibility:-public} --store ${backend:-cube} --file $img_name $properties --name $name --progress --id $img_id ; then
            $OPENSTACK image delete $img_id >/dev/null 2>&1
            [ -z "$img_raw" ] || rm -f "$img_raw"
            cmd rm -f $mf_importing
            echo "[$(date +"%T")] Failed to import image $name"
            return 1
        fi
        $OPENSTACK image set --project ${proj_name:-admin} $img_id >/dev/null 2>&1
    else
        local vol_name=""
        local vol_id=""
        local cinder_id=""
        # Go by the backend behind the volume type, not by its name. A type on any
        # pool of this cluster's Ceph has no glance store (see config_cinder.cpp,
        # AddCephPoolAsStorageBackend), so it is written straight into its pool;
        # taking its backend host "cube" for a glance store left an image in
        # glance-images under admin and made no volume at all (#1447).
        backend=$(os_cinder_get_volume_backend_pool_by_volume_type "$volume_type" | jq -r ".[0] // empty")
        if [ -z "$backend" ] ; then
            [ -z "$img_raw" ] || rm -f "$img_raw"
            cmd rm -f $mf_importing
            Error "volume type $volume_type has no backend pool up"
        fi
        local rbd_pool=$(_os_image_import_rbd_pool "$backend")
        if [ -n "$rbd_pool" ] ; then
            vol_name=$(mktemp -u volume-${name}-XXXX)
            if ! rbd --id cinder import "$img_name" "$rbd_pool/$vol_name" ; then
                [ -z "$img_raw" ] || rm -f "$img_raw"
                cmd rm -f $mf_importing
                Error "failed to import $name into $rbd_pool"
            fi
            vol_id=$(cinder --os-project-domain-name ${domain:-default} --os-project-name ${proj_name:-admin} manage --bootable --name "$name" --volume-type $volume_type $backend "$vol_name" | grep " id" | cut -d"|" -f3)
            if [ -z "$vol_id" ] ; then
                rbd --id cinder rm "$rbd_pool/$vol_name" >/dev/null 2>&1
                [ -z "$img_raw" ] || rm -f "$img_raw"
                cmd rm -f $mf_importing
                Error "failed to manage $rbd_pool/$vol_name as volume $name of ${proj_name:-admin}"
            fi
            $OPENSTACK volume set $(echo $properties | sed "s/--property/--image-property/g") $vol_id
        else
            # an external backend: its glance store is named after it, and the image
            # is only the carrier for a volume made in the chosen project
            img_id=$(uuidgen)
            glance --os-project-domain-name ${domain:-default} --os-project-name admin image-create --disk-format raw --container-format bare --visibility ${visibility:-public} --store ${backend%%@*} --file $img_name $properties --name $name --progress --id $img_id
            local direct_url=$($OPENSTACK image show $img_id -f json | jq -r ".properties.direct_url")
            if [[ "$direct_url" == cinder://* ]] ; then
                cinder_id=${direct_url##*/}
                vol_id=$($OPENSTACK --os-project-domain-name ${domain:-default} --os-project-name ${proj_name:-admin} volume create --type $volume_type --source $cinder_id --bootable $name -f value -c id)
            fi
            if [ -z "$vol_id" ] ; then
                $OPENSTACK image delete $img_id >/dev/null 2>&1
                [ -z "$img_raw" ] || rm -f "$img_raw"
                cmd rm -f $mf_importing
                Error "failed to create volume $name of ${proj_name:-admin} on $volume_type from image $img_id ($direct_url)"
            fi
            $OPENSTACK volume set $(echo $properties | sed "s/--property/--image-property/g") $vol_id
            [ "x$($OPENSTACK volume show $cinder_id -f value -c status)" != "xavailable" ] || $OPENSTACK image delete $img_id
        fi
    fi
    echo "[$(date +"%T")] Finished creating image $name"

    # clean up; the marker removal reaches every node, so an unreachable
    # one must not fail an image that was imported
    [ -z "$img_raw" ] || rm -f "$img_raw"
    cmd rm -f $mf_importing
    return 0
}

os_extpack_image_mount()
{
    local dir=${1:-$CEPHFS_GLANCE_DIR}

    for ext in $(ls -1 ${dir}/*.ext 2>/dev/null) ; do
        local ext_dir=${ext%.ext}
        mkdir -p $ext_dir
        mount -o ro $ext $ext_dir 2>/dev/null || true
    done
}

os_extpack_image_umount()
{
    local dir=${1:-$CEPHFS_GLANCE_DIR}

    for ext in $(ls  -1 ${dir}/*.ext 2>/dev/null) ; do
        local ext_dir=${ext%.ext}
        umount $ext_dir 2>/dev/null || true
        rmdir $ext_dir 2>/dev/null || true
    done
}

os_extpack_image_import()
{
    local dir=$1
    local ext_folder=${2%%:*}
    declare -A PIDS

    local failed=
    pushd $dir/$ext_folder >/dev/null
    for PREFIX in ipa-kernel- ipa-initramfs- amphora- manila- k8s- appfw- rancher-cluster- ; do
        local img=$(ls -1 ${PREFIX}*.{qcow2,vdi,vhd,vhdx,vmdk,ami,raw,img,kernel,tgz} 2>/dev/null | head -1)
        [ -n "$img" ] || continue
        case $PREFIX in
            amphora-)
                os_octavia_image_import ${dir}/${ext_folder} $img
                ;;
            manila-)
                os_manila_image_import ${dir}/${ext_folder} $img
                ;;
            ipa-kernel-)
                os_ironic_deploy_kernel_import ${dir}/${ext_folder} $img
                ;;
            ipa-initramfs-)
                os_ironic_deploy_initramfs_import ${dir}/${ext_folder} $img
                ;;
            k8s-|rancher-cluster-)
                local olds=$($OPENSTACK image list -f value --property name=${img%_*.*} -c ID)
                if [ -n "$olds" ] ; then
                    $OPENSTACK image delete $olds 2>/dev/null
                fi
                os_image_import_with_attrs default $dir/${ext_folder} $img ${img%_*.*}
                ;;
            appfw-)
                local appfw_dir=/opt/appfw/images/
                cmd -c "mkdir -p $appfw_dir"
                ( tar xf $dir/$ext_folder/$img -C $appfw_dir && cubectl node rsync -r control $appfw_dir )
                ;;
            *) echo "Unknown builtin image prefix: $PREFIX" ;;
        esac
        [ $? -eq 0 ] || { echo "Failed to import $img" ; failed+=" $img" ; }
    done
    popd >/dev/null

    $OPENSTACK image list
    os_extpack_image_umount $dir
    if [ -n "$failed" ] ; then
        echo "Failed to import from $ext_folder:$failed"
        return 1
    fi
}

os_image_import_list()
{
    local dir=${1:-$CEPHFS_GLANCE_DIR}
    local prefix=$2

    cd $dir
    ls -la ${prefix}*.{qcow2,vdi,vhd,vhdx,vmdk,ami,raw,img,kernel} 2>/dev/null | awk '{print $9}'
    ls -la */${prefix}*.{qcow2,vdi,vhd,vhdx,vmdk,ami,raw,img,kernel} 2>/dev/null | awk '{print $9}'
}

os_image_import_extpack_list()
{
    local dir=${1:-$CEPHFS_GLANCE_DIR}

    for ext in $(ls -1 ${dir}/*.ext 2>/dev/null) ; do
        local ext_dir=${ext%.ext}
        echo -n "${ext_dir##*/}: "
        pushd $ext_dir >/dev/null
        ls *.{qcow2,vdi,vhd,vhdx,vmdk,ami,raw,img,kernel,tgz} 2>/dev/null | xargs
        popd >/dev/null
    done
}

os_volume_type_list()
{
    openstack volume type list -f value -c Name  | grep -v __DEFAULT__
}

_os_volume_type_rows()
{
    local types
    types=$($OPENSTACK volume type list --long -f json -c ID -c Name -c Properties) || return 1
    jq -r --arg n "$1" 'sort_by(.ID)[] | select(.Name == $n) |
        "\(.ID) \(if (.Properties.volume_backend_name // "") != "" then 1 else 0 end)"' <<< "$types"
}

# A delete that failed because another node deleted the type first is not an error;
# any other failure, an unreachable API included, is.
_os_volume_type_gone()
{
    $OPENSTACK volume type show "$1" 2>&1 >/dev/null | grep -q "No volumetype with a name or ID"
}

# Every control node runs this in the same commit, and Cinder accepts two creates
# of one name that arrive together. So settle on one type by ID: every caller keeps
# the lowest ID and deletes the rest, and nothing after the create goes by name.
os_volume_type_create()
{
    local name=$1
    local backend_name=$2
    local rows keep tagged id tag attempt

    for attempt in 1 2 3 ; do
        rows=$(_os_volume_type_rows "$name") || {
            echo "Error: cannot list volume types for $name" >&2
            return 1
        }
        if [ -z "$rows" ] ; then
            $OPENSTACK volume type create --property "volume_backend_name=$backend_name" "$name" || :
            rows=$(_os_volume_type_rows "$name") || {
                echo "Error: cannot list volume types for $name" >&2
                return 1
            }
            [ -n "$rows" ] || continue
        fi
        read -r keep tagged <<< "$rows"
        while read -r id tag ; do
            [ "$id" = "$keep" ] && continue
            echo "delete duplicate volume type $name ($id)"
            if ! $OPENSTACK volume type delete "$id" && ! _os_volume_type_gone "$id" ; then
                echo "Error: cannot delete duplicate volume type $name ($id)" >&2
                return 1
            fi
        done <<< "$rows"
        if [ "$tagged" = 0 ] ; then
            $OPENSTACK volume type set --property "volume_backend_name=$backend_name" "$keep" || continue
        fi
        rows=$(_os_volume_type_rows "$name") || {
            echo "Error: cannot list volume types for $name" >&2
            return 1
        }
        if [ "$rows" = "$keep 1" ] ; then
            echo "volume type $name ready ($keep)"
            return 0
        fi
    done
    echo "Error: cannot settle on one volume type named $name" >&2
    return 1
}

os_volume_type_clear()
{
    local backend_list=${1:-CubeStorage}
    local types rows id name rc=0

    types=$($OPENSTACK volume type list --long -f json -c ID -c Name) || {
        echo "Error: cannot list volume types" >&2
        return 1
    }
    rows=$(jq -r '.[] | [.ID, .Name] | @tsv' <<< "$types") || {
        echo "Error: cannot parse volume types" >&2
        return 1
    }
    while IFS=$'\t' read -r id name ; do
        [ -n "$id" ] || continue
        case ",$backend_list," in
            *",$name,"*) continue ;;
        esac
        [ "$name" = __DEFAULT__ ] && continue
        echo "delete volume type $name ($id)"
        if ! $OPENSTACK volume type delete "$id" && ! _os_volume_type_gone "$id" ; then
            echo "Error: failed to delete volume type $name ($id)" >&2
            rc=1
        fi
    done <<< "$rows"
    return "$rc"
}

os_endpoint_snapshot_create()
{
    local timeout=${1:-30}

    local i=0
    while [ $i -lt $timeout ] ; do
        $OPENSTACK endpoint list -f value -c ID -c Region -c "Service Type" -c Interface -c URL > $EP_SNAPSHOT
        if [ $(cat $EP_SNAPSHOT | wc -l) -gt 3 ] ; then
            echo "created endpoint snapshot successfully"
            return 0
        else
            echo "failed to create endpoint snapshot. retry again"
            sleep 1
        fi
        i=$(expr $i + 1)
    done
    rm -f $EP_SNAPSHOT
    return -1
}

os_keystone_endpoint_update()
{
    local pub=$1
    local adm=$2
    local intr=$3

    local pub_id=$(cat $EP_SNAPSHOT | grep " identity " | grep public | awk '{print $1}' | tr -d '\n')
    local admin_id=$(cat $EP_SNAPSHOT | grep " identity " | grep admin | awk '{print $1}' | tr -d '\n')
    local intr_id=$(cat $EP_SNAPSHOT | grep " identity " | grep internal | awk '{print $1}' | tr -d '\n')
    /usr/bin/mariadb -u root -D keystone -e "UPDATE endpoint set url='$pub' where id='$pub_id'"
    /usr/bin/mariadb -u root -D keystone -e "UPDATE endpoint set url='$adm' where id='$admin_id'"
    /usr/bin/mariadb -u root -D keystone -e "UPDATE endpoint set url='$intr' where id='$intr_id'"
}

os_keystone_idp_config()
{
    local shared_id=$1
    local fed_dir=/etc/httpd/federation
    mkdir -p $fed_dir && rm -f $fed_dir/*
    cd $fed_dir && /usr/libexec/mod_auth_mellon/mellon_create_metadata.sh https://$shared_id:5443/v3/mellon/metadata https://$shared_id:5443/v3/mellon/
    # mellon_create_metadata.sh names its files after the entity ID with every character but
    # [0-9A-Za-z.] turned into "_", so an FQDN's "-" changes as well as the URL's punctuation
    local base=$(echo "https://$shared_id:5443/v3/mellon/metadata" | sed 's/[^0-9A-Za-z.]/_/g' | sed 's/__*/_/g')
    mv $fed_dir/$base.key $fed_dir/v3.key
    mv $fed_dir/$base.cert $fed_dir/v3.cert
    mv $fed_dir/$base.xml $fed_dir/v3.xml
    cat $fed_dir/v3.xml | xmllint --format - > /etc/keycloak/keystone_sp_metadata.xml
    cp -f /etc/httpd/conf.d/v3_mellon_keycloak_master.conf.def /etc/httpd/conf.d/v3_mellon_keycloak_master.conf

    # keystone_idp commits after the apache2/keystone modules have already started httpd,
    # so the mellon config above is only on disk -- reload to put it in the running server.
    # Without this, /v3/auth/OS-FEDERATION/websso/mapped bypasses mellon and keystone
    # answers 401 until the next unrelated httpd restart.
    # the mellon conf references the keycloak metadata; reloading without it kills httpd
    if [ ! -s /etc/keycloak/saml-metadata.xml ] ; then
        log_warning "os_keystone_idp_config: keycloak saml metadata missing, httpd reload deferred to keycloak"
    elif systemctl is-active --quiet httpd ; then
        systemctl reload httpd
    fi

    Quiet -n $TERRAFORM_CUBE apply \
          -auto-approve -target=module.keycloak_keystone \
          -var "cube_controller=${shared_id}" \
          "-var-file=${TERRAFORM_VAR_FILE_KEYCLOAK_ADMIN_PASSWORD}"
}

# Restore the modern role chain and bridge the legacy _member_ role onto it.
#
# keystone-manage bootstrap builds admin -> manager -> member -> reader
# (keystone/cmd/bootstrap.py, _bootstrap_{admin,manager,member}_role). CubeCOS used to
# delete `member` right after bootstrap, which took the implications hanging off it with
# it, so no upstream "new default" policy keyed on role:member could ever match and
# _member_ users lost access in Skyline (cubecos#216).
#
# Repair the whole chain, not just member->reader. Caracal inserted `manager` between
# admin and member -- yoga wired admin -> member directly -- so admin now reaches member
# only through manager. Measured on cc1: delete the manager->member link alone and admin's
# effective roles collapse from {admin,manager,member,reader} to {admin,manager}. Any
# policy that defaults to role:member alone then denies admin. barbican's secrets:post is
# not one: barbican has only ever enforced its legacy rules (cubecos#658).
#
# The links are the part that goes missing. Caracal marks the default roles immutable, so
# on a caracal cluster the roles themselves cannot be deleted -- the loop below is for a
# cluster arriving from a release that had no `manager` at all, or that deleted `member`
# and took the implications hanging off it with it. It creates them --immutable, as
# bootstrap does: `keystone-status upgrade check` fails any of admin/member/reader that is
# not, and an immutable role still takes implications.
#
# This restores the chain and adds _member_ -> member, so every existing _member_
# assignment grants member and reader at token issue with no assignment changes.
# Idempotent -- migrate_keystone_member_role runs it once per rootfs, fresh or upgraded.
os_keystone_legacy_member_role_setup()
{
    local prior implied role

    for role in manager member reader ; do
        if ! $OPENSTACK role show $role >/dev/null 2>&1 ; then
            Quiet -n $OPENSTACK role create --immutable $role
        fi
    done

    # "<prior id> <prior name> <implied id> <implied name>" per line
    local existing=$($OPENSTACK implied role list -f value 2>/dev/null | awk '{print $2" "$4}')

    # The first three are upstream's chain; _member_ -> member is the CubeCOS bridge onto it.
    for pair in "admin manager" "manager member" "member reader" "_member_ member" ; do
        prior=${pair% *}
        implied=${pair#* }
        if ! echo "$existing" | grep -qx "$prior $implied" ; then
            Quiet -n $OPENSTACK implied role create $prior --implied-role $implied
        fi
    done

    $OPENSTACK implied role list -f value | awk '{print $2" implies "$4}'
}

# Dry run for os_keystone_migrate_legacy_member_role: show what still holds _member_.
os_keystone_legacy_member_role_report()
{
    if ! $OPENSTACK role show _member_ >/dev/null 2>&1 ; then
        echo "Legacy role _member_ does not exist; nothing to migrate."
        return 0
    fi

    echo "Principals holding the legacy _member_ role:"
    $OPENSTACK role assignment list --role _member_ --names -f value -c User -c Group -c Project -c Domain |
        sed 's/^/  /'
    echo "Principals already holding member:"
    $OPENSTACK role assignment list --role member --names -f value -c User -c Group -c Project -c Domain 2>/dev/null |
        sed 's/^/  /'
}

# Give every principal holding the legacy _member_ role an equivalent `member`
# assignment, so the implied-role bridge above stops being load-bearing. Handles both
# user and group assignments, project- and domain-scoped. Idempotent: `role add` on an
# assignment that already exists is a no-op.
os_keystone_migrate_legacy_member_role()
{
    local total=0 added=0 skipped=0

    if ! $OPENSTACK role show _member_ >/dev/null 2>&1 ; then
        echo "Legacy role _member_ does not exist; nothing to migrate."
        return 0
    fi
    if ! $OPENSTACK role show member >/dev/null 2>&1 ; then
        echo "Role member does not exist; run os_keystone_legacy_member_role_setup first." >&2
        return 1
    fi

    local assignments=$($OPENSTACK role assignment list --role _member_ --names -f json)

    while read -r line ; do
        [ -n "$line" ] || continue
        total=$((total + 1))

        local user=$(echo "$line" | jq -r '.User // empty')
        local group=$(echo "$line" | jq -r '.Group // empty')
        local project=$(echo "$line" | jq -r '.Project // empty')
        local domain=$(echo "$line" | jq -r '.Domain // empty')

        local actor=""
        [ -n "$user" ] && actor="--user ${user%@*} --user-domain ${user#*@}"
        [ -n "$group" ] && actor="--group ${group%@*} --group-domain ${group#*@}"

        local scope=""
        [ -n "$project" ] && scope="--project ${project%@*} --project-domain ${project#*@}"
        [ -n "$domain" ] && scope="--domain ${domain%@*}"

        if [ -z "$actor" ] || [ -z "$scope" ] ; then
            echo "  skip: unsupported assignment $line"
            skipped=$((skipped + 1))
            continue
        fi

        if $OPENSTACK role add $actor $scope member ; then
            echo "  ok:   member <- ${user:-$group} on ${project:-$domain}"
            added=$((added + 1))
        else
            echo "  fail: ${user:-$group} on ${project:-$domain}" >&2
            skipped=$((skipped + 1))
        fi
    done <<< "$(echo "$assignments" | jq -c '.[]')"

    echo "Legacy _member_ assignments: $total, member granted: $added, skipped: $skipped"
}

os_endpoint_url_set()
{
    local srv=$1
    local rgn=$2
    local interface=$3
    local url=$4
    local old_url=$(cat $EP_SNAPSHOT | grep " $srv " | grep $interface | awk '{print $5}' | uniq)
    if [ "$url" != "$old_url" ] ; then
        readarray id_array <<<"$(cat $EP_SNAPSHOT | grep " $srv " | grep $interface | awk '{print $1}')"
        declare -p id_array > /dev/null
        for id in "${id_array[@]}" ; do
            $OPENSTACK endpoint set --region $rgn --service $srv --interface $interface --url $url $id
        done
    fi
}

os_endpoint_update()
{
    local srv=$1
    local rgn=$2
    local pub=$3
    local adm=$4
    local intr=$5

    if [ -f $EP_SNAPSHOT -a $(cat $EP_SNAPSHOT 2>/dev/null | grep $srv | wc -l) -ge 3 ] ; then
        #update
        os_endpoint_url_set $srv $rgn public $pub
        os_endpoint_url_set $srv $rgn admin $adm
        os_endpoint_url_set $srv $rgn internal $intr
    else
        #create
        $OPENSTACK endpoint create --region $rgn $srv public $pub
        $OPENSTACK endpoint create --region $rgn $srv admin $adm
        $OPENSTACK endpoint create --region $rgn $srv internal $intr
    fi
}

os_nova_service_remove()
{
    local host=$1
    local binary=$2
    local srv_ironic_id=$($OPENSTACK compute service list -f value -c ID -c Host -c Binary | grep "$binary.*$host-ironic" | awk '{print $1}')
    if [ -n "$srv_ironic_id" ] ; then
        /usr/bin/mariadb -u root -D nova -e "delete from services where id = '$srv_ironic_id'"
    fi
    local srv_id
    srv_id=$($OPENSTACK compute service list --host $host --service $binary -f value -c ID) || return 1
    if [ -n "$srv_id" ] ; then
        $OPENSTACK compute service set --disable $host $binary || return 1
        $OPENSTACK compute service delete $srv_id || return 1
        echo "deleted $binary service $srv_id of $host"
    fi
}

# Release what node $1's resource provider still holds for instances that live elsewhere now,
# so its nova-compute service can be deleted (cluster remove_node). Nova keeps an evacuated
# instance's source allocation under the instance's own uuid and releases it only when the
# source compute starts again, which a removed node never does. Deleting that consumer would
# also drop the instance's allocation on its new host, so only this provider's part goes.
os_nova_allocations_release()
{
    local host=$1 rp allocations consumers c where
    rp=$($OPENSTACK resource provider list --name $host -f value -c uuid) || return 1
    [ -n "$rp" ] || return 0
    allocations=$($OPENSTACK --os-placement-api-version 1.28 resource provider show $rp --allocations -f json) || return 1
    consumers=$(echo "$allocations" | jq -r '(.allocations // {}) | keys[]') || return 1
    for c in $consumers ; do
        where=$($OPENSTACK server show $c -f value -c OS-EXT-SRV-ATTR:host 2>/dev/null)
        if [ "$where" = "$host" ] ; then
            echo "instance $c is still on $host" >&2
            return 1
        fi
        $OPENSTACK --os-placement-api-version 1.28 resource provider allocation unset --provider $rp $c >/dev/null || return 1
        echo "released the allocation of $c on $host${where:+, an instance now on $where}"
    done
}

os_nova_cell_update()
{
    local cell0_db=$1
    readarray uuid_array <<<"$(nova-manage cell_v2 list_cells | grep cell | awk '{print $4}')"
    declare -p uuid_array > /dev/null
    for uuid in "${uuid_array[@]}" ; do
        local id=$(echo $uuid | tr -d '\n')
        if [ "$id" == "00000000-0000-0000-0000-000000000000" ] ; then
            nova-manage cell_v2 update_cell --cell_uuid $id --transport-url "none:///" --database_connection "$cell0_db"
        else
            nova-manage cell_v2 update_cell --cell_uuid $id
        fi
    done
}

os_nova_non_active_server_list()
{
    local list=$($OPENSTACK server list --all-project -f value -c Name -c ID -c Status | grep -v -e " ACTIVE" -e " SHUTOFF")

    if [ -n "$list" ] ; then
        if [ "$VERBOSE" == "1" ] ; then
            echo "$list" | awk '{printf "%-60s (ID: %s, Status: %s)\n", $2, $1, $3}'
            echo "all"
        else
            echo "$list" | awk '{print $1}'
            echo "$list" | awk '{print $1}' | tr '\n' ' '
        fi
    fi
}

os_nova_server_list()
{
    local list=$($OPENSTACK server list --all-project -f value -c Name -c ID)

    if [ -n "$list" ] ; then
        if [ "$VERBOSE" == "1" ] ; then
            echo "$list"
        else
            echo "$list" | awk '{print $1}'
        fi
    fi
}

os_nova_instance_reset()
{
    local instance_ids=$@

    Quiet -n nova reset-state --active $instance_ids 2>/dev/null
}

os_nova_instance_hardreboot()
{
    local instance_ids=$@

    for server_id in $instance_ids ; do
        Quiet -n $OPENSTACK server reboot --hard $server_id --wait 2>/dev/null
        [ $? -eq 0 ] && echo "Hard rebooted instance: $server_id"
    done
}

os_nova_hci_reserved_mem_mb()
{
    # Reserve what the local OSDs may use under cache autotune.
    local targets=$($HEX_SDK ceph_osd_memory_targets 2>/dev/null)
    if [ -n "$targets" ] ; then
        echo -n "$targets" | awk '{s += $3} END {printf "%d", s / 1048576}'
        return 0
    fi

    # No OSD mounted yet: estimate from the raw disk size.
    # Ask lsblk for the root partition's parent disk rather than stripping trailing
    # digits off its name: '.*[^0-9]' turns nvme1n1p5 into nvme1n1p, which then matches
    # nothing, so the system disk stays in the sum. sda5 -> sda happens to work, which is
    # why this only shows up on nvme/mmcblk roots.
    local sysdev=$(lsblk -no pkname "$(findmnt -no SOURCE /)" 2>/dev/null | head -1)
    # Compare the whole NAME field: 'grep -v $sysdev' is a substring match (sda would also
    # drop sdaa) and, when sysdev came back empty, dropped every line and reserved nothing.
    local size_in_bytes=$(lsblk -dlbn --sort name -o NAME,SIZE,TYPE,TRAN | /bin/grep disk | /bin/grep -v usb | awk -v s="$sysdev" '$1 != s {print $2}' | paste -sd+ - | bc)
    local reserved_mem_mb=$(( size_in_bytes / 10000000000 * 17 ))
    echo -n $reserved_mem_mb
}

os_nova_instance_reset_pass()
{
    local srv_id=${1:-NOSUCHSERVERID}
    shift
    local user=${1:-NOUSERNAME}
    shift
    local pass=${*:-NOPASS}
    local q_user q_pass
    printf -v q_user '%q' "$user"
    printf -v q_pass '%q' "$pass"
    local srv_info_json=$($OPENSTACK server show $srv_id -f json)
    local node=$(echo $srv_info_json  | jq -r '."OS-EXT-SRV-ATTR:host"')
    local inst=$(echo $srv_info_json  | jq -r '."OS-EXT-SRV-ATTR:instance_name"')

    if remote_run $node virsh list | grep -q $inst ; then
        if [ $(echo $pass | wc -c) -gt 100 ] ; then
            local inst_sshkey=$(mktemp -u /tmp/inst_sshkey_XXXX.pub)
            remote_run $node echo "$q_pass" >$inst_sshkey
            remote_run $node "virsh set-user-sshkeys --domain $inst --user $q_user --reset >/dev/null" || echo "Failed to reset sshkey for $user"
            remote_run $node "virsh set-user-sshkeys --domain $inst --user $q_user --file $inst_sshkey >/dev/null" || echo "Failed to update sshkey for $user"
            remote_run $node rm -f $inst_sshkey
        else
            remote_run $node "virsh set-user-password --domain $inst --user $q_user $q_pass >/dev/null" || echo "Failed to reset password for $user"
        fi
    fi
}

os_nova_sshkey_create()
{
    local nova_ssh_dir=$1

    mkdir -p $nova_ssh_dir
    cp /root/.ssh/id_rsa $nova_ssh_dir
    echo 'StrictHostKeyChecking no' >> $nova_ssh_dir/config
    cat /root/.ssh/id_rsa.pub >> $nova_ssh_dir/authorized_keys
    chmod 644 $nova_ssh_dir/config
    chmod 600 $nova_ssh_dir/id_rsa $nova_ssh_dir/authorized_keys
    chown -R nova:nova $nova_ssh_dir
}

os_cinder_volume_reset()
{
    local volume_id=$1
    cinder reset-state --state available $volume_id
    cinder reset-state --attach-status detached $volume_id
}

os_cinder_volume_force_detach()
{
    local volume_id=$1

    server_id=$($OPENSTACK volume show $volume_id -f json | jq -r .attachments[].server_id)
    if [ -n "$server_id" ] ; then
        /usr/bin/mariadb -u root -D nova -e "UPDATE block_device_mapping SET deleted=id, deleted_at=NOW() WHERE deleted_at is NULL and volume_id ='$volume_id' LIMIT 1;"
        os_cinder_volume_reset $volume_id
        $OPENSTACK server reboot --hard $server_id
    fi
}

# Derive the uuid of the libvirt secret holding a ceph client.admin key.
#
# Pure: the same seed and location always give the same uuid, on any node and without
# reading any state. That is what lets cinder name a secret in cinder.conf that nova
# defines separately on each hypervisor, with neither side sharing anything but the seed.
os_virsh_secret_uuid()
{
    local seed=$1
    local location=${2:-localhost}
    echo -n "$(uuidgen --sha1 --namespace @dns --name "$seed.$location")"
}

# Define (or redefine) that secret on *this* node and echo its uuid.
#
# Only hypervisors need it: libvirt hands the key to qemu when it opens an rbd volume.
# Cinder needs the uuid, not the secret -- see os_virsh_secret_uuid.
os_virsh_secret_define()
{
    local seed=$1
    local location=${2:-localhost}
    local pass=$3
    local uuid=$(os_virsh_secret_uuid "$seed" "$location")
    if [ -n "$pass" ] ; then
        local secret=$(sshpass -p "$pass" ssh root@$location $CEPH auth get-key client.admin)
    else
        local secret=$($CEPH auth get-key client.admin)
    fi
    local name="$location client.admin secret"
    local old=$(virsh secret-list 2>/dev/null | grep "$name" | awk '{print $1}' | tr -d '\n')

    if [ -n "$secret" ] ; then
        cat > secret.xml <<EOF
<secret ephemeral='no' private='no'>
  <uuid>$uuid</uuid>
  <usage type='ceph'>
    <name>$name</name>
  </usage>
</secret>
EOF
        if [ -n "$old" ] ; then
            virsh secret-undefine $old >/dev/null 2>&1
        fi
        virsh secret-define --file secret.xml >/dev/null 2>&1
        virsh secret-set-value --secret $uuid --base64 $secret >/dev/null 2>&1
        rm -f secret.xml
    fi
    echo -n "$uuid"
}

os_post_failure_host_evacuation()
{
    local host=$1 id
    # skip HA_Enabled=False (amphorae): octavia rebuilds those itself
    for id in $($OPENSTACK server list --all-projects --host $host -f value -c ID) ; do
        if $OPENSTACK server show $id -f json -c properties 2>/dev/null | jq -e '.properties.HA_Enabled == "False"' >/dev/null ; then
            echo "skip $id (HA_Enabled=False)"
            continue
        fi
        # 2.94: keep the power state (2.95+ leaves evacuated instances stopped)
        nova --os-compute-api-version 2.94 evacuate $id
    done
}

os_evac_upgrade_prepare()
{
    local curr=$(firmware_get_active)
    local next=0
    local grub_dir=/boot/grub2

    if (( "$curr" == 1 )) ; then
        next=2
    else
        next=1
    fi

    if cat $grub_dir/info$next | grep -q "firmware_version.*2\.3\.1" ; then
        MountOtherPartition

        local file1=/usr/local/lib/python3.6/site-packages/oslo_messaging/_drivers/impl_rabbit.py
        if [ -f /mnt/target/$file1 ] ; then
            cp -f $file1 $file1.orig
            cp -f /mnt/target/$file1 $file1
        fi

        umount -l /mnt/target
    fi
}

os_pre_failure_host_evacuation()
{
    local host=$1
    local env=${2:-default}

    # planned reboot: mark the host in masakari maintenance BEFORE draining so
    # hostmonitor won't cold-evacuate (rebuild) it while it's deliberately down
    os_segment_host_maintenance "$host" True

    # hand off the active MDS before the host goes down; via $HEX_SDK because
    # MOD=os does not source sdk_ceph (a bare call is a silent no-op)
    $HEX_SDK ceph_mds_evacuate_host "$host"
    # Same reasoning for the OVN SB master: hand it over while this node is
    # still alive, so OVSDB clients get a clean close instead of a vanished VIP.
    $HEX_SDK ovn_sb_evacuate_host "$host"

    # repair+verify the live-migration path (self-gating, fast no-op when
    # healthy); best-effort -- the drain proceeds regardless
    [ "$env" == "upgrade" ] && $HEX_SDK live_migration_gate 120 "$host" repair
    local _t0=$(date +%s) _herr
    log_info "rolling_upgrade drain: host-evacuate-live starting on $host"
    /usr/sbin/hex_log_event -e CLU00007I "interface=system,host=$host,category=cluster,sub=rolling_upgrade,action=drain_start,mode=host-evacuate-live"
    if _herr=$(nova host-evacuate-live $host 2>&1) ; then
        log_info "rolling_upgrade drain: host-evacuate-live done on $host in $(( $(date +%s) - _t0 ))s"
        /usr/sbin/hex_log_event -e CLU00008I "interface=system,host=$host,category=cluster,sub=rolling_upgrade,action=drain_done,mode=host-evacuate-live,elapsed=$(( $(date +%s) - _t0 ))"
    else
        log_error "rolling_upgrade drain: host-evacuate-live on $host reported errors: ${_herr//$'\n'/ }"
        /usr/sbin/hex_log_event -e CLU00006W "interface=system,host=$host,category=cluster,sub=rolling_upgrade,action=migrate_rejected,mode=host-evacuate-live,reason=${_herr//[,$'\n']/ }"
    fi
}


os_cinder_volume_service_remove()
{
    if ! is_control_node ; then
        return 0;
    fi

    /usr/bin/cinder service-disable $HOSTNAME cinder-volume
    /usr/bin/cinder-manage service remove cinder-volume $HOSTNAME
}

os_segment_name_list()
{
    $OPENSTACK segment list -f value -c name
}

os_segment_list()
{
    $OPENSTACK segment list
}

os_maintenance_name_list()
{
    local segment=$1
    $OPENSTACK segment host list $segment -f value -c name -c on_maintenance | grep True | awk '{print $1}'
}

os_segment_add()
{
    local segment=$1
    local host_group=$2
    $OPENSTACK segment create $segment auto COMPUTE
    IFS=',' read -a host_array <<<"$host_group"
    declare -p host_array > /dev/null
    for host in "${host_array[@]}" ; do
        $OPENSTACK segment host create $host COMPUTE SSH $segment
    done
}

os_segment_delete()
{
    local segment=$1
    $OPENSTACK segment delete $segment
}

os_segment_show()
{
    local segment=$1
    $OPENSTACK segment host list $segment
}

os_compute_node_production_set()
{
    local segment=$1
    local hostname=$2
    local info=$($OPENSTACK segment host list $segment -f value -c uuid -c name -c failover_segment_id | grep $hostname)
    $OPENSTACK segment host update --on_maintenance False $(echo $info | awk '{print $3}') $(echo $info | awk '{print $1}')
    $OPENSTACK compute service set --enable $hostname nova-compute
}

os_masakari_job_list()
{
    $OPENSTACK notification list
}

# params:
# $1: file dir (required)
# $2: file name  (required)
os_octavia_image_import()
{
    local dir=$1
    local file=$2

    # An old image a live amphora still boots from cannot be deleted: the amphora's disk
    # is an RBD clone of the image's protected snapshot, so glance refuses, and on a
    # cluster upgraded with load balancers in place that is every old image. So tag
    # only the image imported here, and take the tag off each old one that survived.
    # octavia boots every new amphora, and every failover, from the newest image tagged
    # amp_image_tag ("amphora"), and warns when more than one carries it; tagging "the"
    # image by name tagged nothing once two shared it, and left the amphorae on the old
    # agent. A survivor is harmless untagged and goes at the next import once no
    # amphora uses it.
    local olds=$($OPENSTACK image list -f value --property name=amphora-x64-haproxy -c ID)
    if [ -n "$olds" ] ; then
        $OPENSTACK image delete $olds 2>/dev/null
    fi
    os_image_import $dir $file amphora-x64-haproxy "--visibility private" || return 1
    local id news=$($OPENSTACK image list -f value --property name=amphora-x64-haproxy -c ID | grep -vxF "$olds")
    [ -n "$news" ] || return 1
    local rc=0
    for id in $news ; do
        $OPENSTACK image set --tag amphora $id || { echo "Failed to tag amphora-x64-haproxy image $id" ; rc=1 ; }
    done
    for id in $($OPENSTACK image list -f value --property name=amphora-x64-haproxy -c ID | grep -xF "$olds") ; do
        $OPENSTACK image unset --tag amphora $id || { echo "Failed to untag amphora-x64-haproxy image $id" ; rc=1 ; }
    done
    return $rc
}

os_octavia_init()
{
    if ! is_control_node ; then
        return 0
    fi

    # amphorae, VIP ports and LB security groups live in the service_auth project (admin);
    # lifted once so a quota the operator sets later is kept
    if [ ! -f "/etc/appliance/state/octavia_quota_done" ] ; then
        $OPENSTACK quota set --force --secgroups -1 --secgroup-rules -1 --ports -1 \
            --instances -1 --cores -1 --ram -1 admin && touch /etc/appliance/state/octavia_quota_done
    fi

    if [ -f "/etc/appliance/state/octavia_init_done" ] ; then
        return 0
    else
        # sanitize dependent resources before re-creating Octavia
        $OPENSTACK network list -f value | grep "lb-mgmt-net \[\]" 2>/dev/null | cut -d' ' -f1 | xargs -i $OPENSTACK network delete {} || true

        # lb-hmgr-sec-grp, lb-mgmt-sec-grp
        if [ $($OPENSTACK security group list -f value | grep "lb[-]" | wc -l) -gt 2 ] ; then
            $OPENSTACK security group list -f value | grep "lb[-]" | cut -d' ' -f1 | xargs -i $OPENSTACK security group delete {} || true
        fi
    fi

    local net_cidr=$1
    local net_id=$($OPENSTACK network list | awk '/ lb-mgmt-net / {print $2}')
    local sub_id=$($OPENSTACK subnet list | awk ' / lb-mgmt-subnet / {print $2}')
    local key=$($OPENSTACK keypair list -f value -c Name | grep octavia_ssh_key)
    local flavors=$($OPENSTACK flavor list --all -f value -c ID)
    local flavor_id_o=$(echo "$flavors" | grep 16443)
    local flavor_id_d=$(echo "$flavors" | grep 16444)
    local flavor_id_s=$(echo "$flavors" | grep 16445)
    local flavor_id_m=$(echo "$flavors" | grep 16446)
    local flavor_id_l=$(echo "$flavors" | grep 16447)
    local secgrps=$($OPENSTACK security group list)
    local secgrp_id=$(echo "$secgrps" | awk ' / lb-mgmt-sec-grp / {print $2}')
    local hmgr_secgrp_id=$(echo "$secgrps" | awk ' / lb-hmgr-sec-grp / {print $2}')

    # how many tasks has been done
    init_done=0

    if [ -z "$net_id" ] ; then
        init_done=$(( init_done + 1 ))
        $OPENSTACK network create lb-mgmt-net
    fi

    if [ -z "$sub_id" ] ; then
        init_done=$(( init_done + 1 ))
        $OPENSTACK subnet create --subnet-range $net_cidr --network lb-mgmt-net lb-mgmt-subnet
        $OPENSTACK subnet set --gateway none lb-mgmt-subnet
    fi

    if [ -z "$key" ] ; then
        init_done=$(( init_done + 1 ))
        $OPENSTACK keypair create --public-key /etc/octavia/octavia_ssh_key.pub octavia_ssh_key
    fi

    if [ -z "$flavor_id_o" ] ; then
        init_done=$(( init_done + 1 ))
        $OPENSTACK flavor create --id 16443 --ram 1024 --disk 20 --vcpus 1 --private m1.amphora
    fi

    if [ -z "$flavor_id_d" ] ; then
        init_done=$(( init_done + 1 ))
        $OPENSTACK flavor create --id 16444 --ram 1024 --disk 20 --vcpus 1 --private d2.amphora
        $OPENSTACK loadbalancer flavorprofile create --name amphora-default --provider amphora --flavor-data '{"compute_flavor": "16444"}'
        $OPENSTACK loadbalancer flavor create --name DEFAULT --flavorprofile amphora-default --description "pool less then 10 members." --enable
    fi

    if [ -z "$flavor_id_s" ] ; then
        init_done=$(( init_done + 1 ))
        $OPENSTACK flavor create --id 16445 --ram 2048 --disk 20 --vcpus 2 --private s2.amphora
        $OPENSTACK loadbalancer flavorprofile create --name amphora-small --provider amphora --flavor-data '{"compute_flavor": "16445"}'
        $OPENSTACK loadbalancer flavor create --name SMALL --flavorprofile amphora-small --description "pool less then 30 members." --enable
    fi

    if [ -z "$flavor_id_m" ] ; then
        init_done=$(( init_done + 1 ))
        $OPENSTACK flavor create --id 16446 --ram 4096 --disk 20 --vcpus 4 --property hw:cpu_sockets=1 --property hw:cpu_cores=2 --property hw:cpu_threads=2 --private m2.amphora
        $OPENSTACK loadbalancer flavorprofile create --name amphora-medium --provider amphora --flavor-data '{"compute_flavor": "16446"}'
        $OPENSTACK loadbalancer flavor create --name MEDIUM --flavorprofile amphora-medium --description "pool less then 300 members." --enable
    fi

    if [ -z "$flavor_id_l" ] ; then
        init_done=$(( init_done + 1 ))
        $OPENSTACK flavor create --id 16447 --ram 8192 --disk 20 --vcpus 8 --property hw:cpu_sockets=2 --property hw:cpu_cores=2 --property hw:cpu_threads=2 --private l2.amphora
        $OPENSTACK loadbalancer flavorprofile create --name amphora-large --provider amphora --flavor-data '{"compute_flavor": "16447"}'
        $OPENSTACK loadbalancer flavor create --name LARGE --flavorprofile amphora-large --description "pool less then 3000 members." --enable
    fi

    if [ -z "$secgrp_id" ] ; then
        init_done=$(( init_done + 1 ))
        $OPENSTACK security group create lb-mgmt-sec-grp
        $OPENSTACK security group rule create --protocol icmp lb-mgmt-sec-grp
        $OPENSTACK security group rule create --protocol tcp --dst-port 22 lb-mgmt-sec-grp
        $OPENSTACK security group rule create --protocol tcp --dst-port 9443 lb-mgmt-sec-grp
        $OPENSTACK security group rule create --protocol icmpv6 --ethertype IPv6 --remote-ip ::/0 lb-mgmt-sec-grp
        $OPENSTACK security group rule create --protocol tcp --dst-port 22 --ethertype IPv6 --remote-ip ::/0 lb-mgmt-sec-grp
        $OPENSTACK security group rule create --protocol tcp --dst-port 9443 --ethertype IPv6 --remote-ip ::/0 lb-mgmt-sec-grp
    fi

    if [ -z "$hmgr_secgrp_id" ] ; then
        init_done=$(( init_done + 1 ))
        $OPENSTACK security group create lb-hmgr-sec-grp
        $OPENSTACK security group rule create --protocol udp --dst-port 5555 lb-hmgr-sec-grp
        $OPENSTACK security group rule create --protocol udp --dst-port 5555 --ethertype IPv6 --remote-ip ::/0 lb-hmgr-sec-grp
    fi

    if [ $init_done -eq 0 ] ; then
        touch /etc/appliance/state/octavia_init_done
    fi
}

# Master drives reinit_octavia on each other first-three-compute node so the
# peers create their health-mgr port + o-hm0 (cluster_start is master-only; a
# non-master reinit skips the master-only network setup). Idempotent.
os_octavia_init_peers()
{
    # Peers keep their port, ids and services across a reboot and restore
    # o-hm0 themselves (PostBootRecovery); check/bring it up in parallel and
    # reinit only on failure. An upgrade roll still reinits (config changes).
    local fast=1
    [ "$($HEX_SDK power_roll_kind_active 2>/dev/null)" = "upgrade" ] && fast=0

    local node pids=()
    for node in "${CUBE_NODE_COMPUTE_HOSTNAMES[@]}" ; do
        [ "$node" = "$(hostname)" ] && continue
        if remote_run $node hex_sdk is_first_three_compute_node ; then
            if [ $fast -eq 1 ] ; then
                ( remote_run $node hex_sdk os_octavia_node_fast_up || Quiet -n remote_run $node hex_config reinit_octavia ) </dev/null &
                pids+=($!)
            else
                Quiet -n remote_run $node hex_config reinit_octavia
            fi
        fi
    done
    [ ${#pids[@]} -eq 0 ] || wait "${pids[@]}"
    return 0
}

# Restart-roll fast path for a peer (see os_octavia_init_peers): no port
# recreate, no reconfig. Non-zero -> caller falls back to reinit_octavia.
os_octavia_node_fast_up()
{
    [ -f /run/cube_commit_done ] || return 1
    os_octavia_cfg_ids_ok || return 1
    os_octavia_hm0_up || return 1
    /sbin/ip -4 addr show octavia-hm0 2>/dev/null | grep -q inet || return 1
    /usr/sbin/route -n | grep -q octavia-hm0 || return 1
    systemctl is-active -q octavia-worker || systemctl start octavia-worker
    systemctl is-active -q octavia-health-manager || systemctl start octavia-health-manager
    systemctl is-active -q octavia-worker || return 1
    # held by its boot gate, it retries until the gate opens
    os_octavia_hm_gated || systemctl is-active -q octavia-health-manager
}

# True while cube-planned-maintenance.conf refuses octavia-health-manager.
os_octavia_hm_gated()
{
    [ -e $PLANNED_MAINT_MARKER ] || ! cube_failover_gate_open
}

# Set when this boot's os_octavia_boot_node_up brought o-hm0 up (/run: per boot).
OCTAVIA_BOOT_UP_MARK=/run/cube_octavia_boot_up

# Restart roll: bring up this node's own o-hm0 in its own roll step. Skipped
# when this boot already did and o-hm0 still has its ip, route and worker.
os_octavia_roll_node_up()
{
    is_rolling_restart_boot || return 0
    if [ -e "$OCTAVIA_BOOT_UP_MARK" ] && /sbin/ip -4 addr show octavia-hm0 2>/dev/null | grep -q inet && \
       /usr/sbin/route -n | grep -q octavia-hm0 && systemctl is-active -q octavia-worker ; then
        return 0
    fi
    os_octavia_boot_node_up
}

# Any boot: o-hm0 loses its ip/route on reboot; bring it up on this node.
os_octavia_boot_node_up()
{
    is_first_three_compute_node || return 0
    os_octavia_node_fast_up && { touch "$OCTAVIA_BOOT_UP_MARK" ; return 0 ; }
    Quiet -n $HEX_CFG reinit_octavia
}

# True if a health-manager node other than $1 has o-hm0 IPv4 + health-manager
# active, or if there is no other health-manager node to ask.
os_octavia_hm_peer_ready()
{
    local skip=$1 node others=0
    for node in $(cubectl node list -r compute -j | jq -r '.[].hostname' | head -3) ; do
        [ "$node" = "$skip" ] && continue
        others=1
        remote_run $node "ip -4 addr show octavia-hm0 2>/dev/null | grep -q inet && systemctl is-active -q octavia-health-manager" </dev/null >/dev/null 2>&1 && return 0
    done
    [ $others -eq 0 ]
}

os_octavia_node_init()
{
    if [ ! -f /run/cube_commit_done  ] ; then
        return 0
    fi

    local port_ip=$1
    local port_name="octavia-hmgr-port-$(hostname)"

    local init=$($OPENSTACK port list -f value | grep $port_name | grep ACTIVE | wc -l)
    if [ $init -eq 0 ] ; then
        # sanitize dependent resources before re-creating the health-mgr port
        $OPENSTACK port list -f value | grep $port_name | cut -d' ' -f1 | xargs -i $OPENSTACK port delete {} || true
        /usr/bin/ovs-vsctl del-port br-int octavia-hm0 || true

        $OPENSTACK port create --security-group lb-hmgr-sec-grp --device-owner Octavia:health-mgr --host=$(hostname) --network lb-mgmt-net --fixed-ip subnet=lb-mgmt-subnet,ip-address=$port_ip $port_name >/dev/null 2>&1
    fi

    # bring the interface up from the neutron port -- single source of the ovs/ip
    # bring-up logic, shared with the lightweight auto-repair path.
    os_octavia_hm0_up || return 0

    if ! systemctl status octavia-worker >/dev/null 2>&1 ; then
        systemctl start octavia-worker
    fi
    if ! systemctl status octavia-health-manager >/dev/null 2>&1 ; then
        systemctl start octavia-health-manager
    fi
}

# Delete the health-manager port os_octavia_node_init created for node $1 (cluster
# remove_node). Only the node itself ever deletes its port, so a removed node's port would
# keep its lb-mgmt address for good (cubecos#106).
os_octavia_node_remove()
{
    local host=$1 ids id
    ids=$($OPENSTACK port list --name octavia-hmgr-port-$host -f value -c ID) || return 1
    for id in $ids ; do
        $OPENSTACK port delete $id || return 1
        echo "deleted the octavia health-manager port $id of $host"
    done
}

# Lightweight octavia-hm0 recovery: bring the health-manager interface back up
# (ovs port + link + ip + route) from the EXISTING neutron port only. Unlike
# reinit_octavia it does NOT recreate the port or run ReconfigMain/service
# reconfig -- so it's ~seconds and idempotent, hence safe to call from the
# periodic auto_repair. Returns non-zero (defer to full reinit_octavia) if the
# node's neutron port is gone -- that heavier case belongs to deliberate repair.
os_octavia_hm0_up()
{
    [ -f /run/cube_commit_done ] || return 0

    local port_name="octavia-hmgr-port-$(hostname)"
    local port_id=$($OPENSTACK port list -f value | grep "$port_name" | awk '{print $1}' | head -1)
    [ -n "$port_id" ] || return 1                       # no port -> needs full reinit

    local show=$($OPENSTACK port show "$port_id" 2>/dev/null)
    local port_ip=$(echo "$show" | grep "fixed_ips.*ip_address" | awk -F"'" '{print $2}')
    local subnet_id=$(echo "$show" | grep "fixed_ips.*ip_address" | awk -F"'" '{print $4}')
    local port_mac=$(echo "$show" | awk '/ mac_address /{print $4}')
    local cidr=$($OPENSTACK subnet show "$subnet_id" 2>/dev/null | awk '/ cidr /{print $4}')
    [ -n "$port_ip" ] && [ -n "$port_mac" ] && [ -n "$cidr" ] || return 1

    if ! /usr/bin/ovs-vsctl port-to-br octavia-hm0 >/dev/null 2>&1 ; then
        /usr/bin/ovs-vsctl -- --may-exist add-port br-int octavia-hm0 -- set Interface octavia-hm0 type=internal -- set Interface octavia-hm0 external-ids:iface-status=active -- set Interface octavia-hm0 external-ids:attached-mac=$port_mac -- set Interface octavia-hm0 external-ids:iface-id=$port_id -- set Interface octavia-hm0 external-ids:skip_cleanup=true
    fi
    /sbin/ip link show octavia-hm0 | grep -q "$port_mac" || /sbin/ip link set octavia-hm0 address $port_mac || true
    /sbin/ip link show octavia-hm0 | grep -q DOWN && /sbin/ip link set octavia-hm0 up || true
    /sbin/ip addr show octavia-hm0 | grep -q "$port_ip" || /sbin/ip addr add $port_ip dev octavia-hm0 || true
    if ! /usr/sbin/route -n | grep -q octavia-hm0 ; then
        /sbin/ip route del $cidr dev octavia-hm0 2>/dev/null || true
        /sbin/ip route add $cidr dev octavia-hm0 || true
    fi
}

# Set by `cluster poweroff`, cleared once the resume completes. The health
# monitors are gated on it by a systemd drop-in. In /etc/appliance/state because
# it has to survive the reboot it spans.
PLANNED_MAINT_MARKER=/etc/appliance/state/cube_planned_maintenance

os_planned_maintenance_active()
{
    [ -e $PLANNED_MAINT_MARKER ]
}

# Marker left behind by a bring-up that never finished. Age-bounded: the
# legitimate window runs to the end of cluster_check_repair_async.
PLANNED_MAINT_STALE_MIN=30

os_planned_maintenance_stale()
{
    [ -e $PLANNED_MAINT_MARKER ] || return 1
    [ -n "$(find $PLANNED_MAINT_MARKER -mmin +$PLANNED_MAINT_STALE_MIN 2>/dev/null)" ]
}

# Write locally then rsync: neither remote_run nor `node exec` carries a
# redirect intact (unquoted "$@", and node exec redirects its own output).
os_planned_maintenance_set()
{
    echo "set=$(date -Is) by=$(hostname)" > $PLANNED_MAINT_MARKER
    Quiet -n cubectl node rsync $PLANNED_MAINT_MARKER
    log_info "planned maintenance: marker set on all nodes"
}

os_planned_maintenance_clear()
{
    Quiet -n cubectl node exec -p "rm -f $PLANNED_MAINT_MARKER"
    log_info "planned maintenance: marker cleared on all nodes"
}

# This node's health-mgr port must be ACTIVE, i.e. bound in OVN. A DOWN port
# still has its ovs port, link and route, so codes 5/6/7 all pass while
# lb-mgmt has no datapath.
os_octavia_hm_port_bound()
{
    [ -f /run/cube_commit_done ] || return 0

    local st=$($OPENSTACK port show "octavia-hmgr-port-$(hostname)" -f value -c status 2>/dev/null)
    [ "x$st" = "xACTIVE" ]
}

# Load balancers left in ERROR.
os_octavia_lb_error_list()
{
    $OPENSTACK loadbalancer list --provisioning-status ERROR -f value -c id 2>/dev/null
}

# Print a message when the amphora image is from another openstack release.
os_octavia_amp_image_release_check()
{
    # release of the venv octavia runs from
    local want=$(readlink -f /usr/bin/octavia-worker 2>/dev/null | sed -n 's;^/opt/openstack-\([^/]*\)/.*;\1;p')
    [ -n "$want" ] || return 0
    local id=$($OPENSTACK image list --tag amphora --sort created_at:desc -f value -c ID 2>/dev/null | head -1)
    [ -n "$id" ] || return 0
    local props=$($OPENSTACK image show $id -f json -c properties 2>/dev/null)
    [ -n "$props" ] || return 0
    # os_image_import writes os_version; images imported before it was renamed carry os_vers
    local vers=$(echo "$props" | jq -r '.properties.os_version // .properties.os_vers // empty')
    if [ -z "$vers" ] ; then
        echo "amphora image release is unknown (image $id has no os_version), controller is $want: import the extpack and fail over load balancers"
        return 0
    fi
    case "$vers" in
        *$want*) ;;
        *) echo "amphora image is $vers, controller is $want: import the extpack and fail over load balancers" ;;
    esac
}

# octavia's own failover: it rebuilds the amphora with the injected config a
# nova rebuild would lose.
os_octavia_lb_failover_errored()
{
    local lb
    for lb in $(os_octavia_lb_error_list) ; do
        log_info "octavia: failover load balancer $lb in ERROR"
        Quiet -n $OPENSTACK loadbalancer failover $lb
    done
}

# Management addresses of the nodes running octavia-health-manager (CommitService).
os_octavia_hm_nodes()
{
    cubectl node list -r compute -j 2>/dev/null | \
        jq -r '.[].ip.management' 2>/dev/null | grep -v '^null$' | head -3 | paste -sd, | tr -d '\n'
}

os_octavia_nid_get()
{
    $OPENSTACK network list | awk '/ lb-mgmt-net / {print $2}' | tr -d '\n'
}

os_octavia_sgid_get()
{
    $OPENSTACK security group list | awk ' / lb-mgmt-sec-grp / {print $2}' | tr -d '\n'
}

# Ports OVN has brought up that neutron still calls DOWN. neutron's OVN port
# status is event-driven with no reconciliation, so a neutron-server whose IDL
# stops delivering Logical_Switch_Port events leaves them DOWN forever and every
# nova build routed to it dies on vif_plugging_timeout. Prints the port ids.
# os_neutron_ovn_port_status_stale [port ...]  -- named ports, or every compute
# port. OVN_PORT_STALE_MIN_AGE (default 90) is how long a port must have been
# DOWN-while-OVN-says-up to count; 0 skips the grace period, which a post-repair
# re-check needs because a repair refreshes the port's updated_at.
os_neutron_ovn_port_status_stale()
{
    local now=$(date -u +%s) p up ts age rc=1
    local min_age=${OVN_PORT_STALE_MIN_AGE:-90}
    local ports="$@"
    if [ -z "$ports" ] ; then
        # port list has no --status filter; take the json and pick the DOWN ones
        ports="$($OPENSTACK port list --device-owner compute:nova -f json 2>/dev/null | \
                 python3 -c 'import sys,json;[print(x["ID"]) for x in json.load(sys.stdin) if x.get("Status")=="DOWN"]' 2>/dev/null)"
    else
        ports="$(for p in $ports ; do
                     [ "x$($OPENSTACK port show $p -f value -c status 2>/dev/null)" = "xDOWN" ] && echo $p
                 done)"
    fi
    for p in $ports ; do
        up=$(ovn-nbctl --timeout=5 get logical_switch_port $p up 2>/dev/null | tr -d '"')
        [ "x$up" = "xtrue" ] || continue
        # skip ports still inside the normal plug window -- a healthy transition
        # is sub-second, so only a stale one is still inconsistent this late
        ts=$($OPENSTACK port show $p -f value -c updated_at 2>/dev/null)
        age=$(( now - $(date -u -d "$ts" +%s 2>/dev/null || echo $now) ))
        [ $age -ge $min_age ] || continue
        echo $p
        rc=0
    done
    return $rc
}

# Make neutron re-derive the status of the given ports. The LSP's enabled field
# is the port's admin_state_up, so toggling it produces the Logical_Switch_Port
# update neutron's LogicalSwitchPortUpdateUpEvent needs; that calls
# set_port_status_up, which also notifies nova -- so a build still inside
# vif_plugging_timeout recovers instead of failing. A neutron-server restart
# achieves the same only because its IDL reconnect re-dumps every port.
os_neutron_ovn_port_status_resync()
{
    local p
    for p in "$@" ; do
        log_info "neutron: re-firing OVN port status for $p"
        $OPENSTACK port set --disable $p 2>/dev/null
        $OPENSTACK port set --enable $p 2>/dev/null
    done
}

# Are this node's lb-mgmt ids actually stamped in octavia.conf? An empty
# amp_boot_network_list makes every amphora build handed to this node's worker
# fail with nova's misleading "Multiple possible networks found".
os_octavia_cfg_ids_ok()
{
    local conf=/etc/octavia/octavia.conf
    [ -f $conf ] || return 0
    grep -qE '^amp_boot_network_list *= *[0-9a-f-]{36}' $conf || return 1
    grep -qE '^amp_secgroup_list *= *[0-9a-f-]{36}' $conf || return 1
}

os_octavia_port_remove()
{
    local lb_id=$1

    readarray pid_array <<<"$(/usr/bin/mariadb -u root -D octavia -e "select * from amphora where load_balancer_id = '$lb_id'" | grep $lb_id | awk '{print $1}')"
    declare -p pid_array > /dev/null
    for pid in "${pid_array[@]}" ; do
        local port_id=$(echo $pid | tr -d '\n')
        $OPENSTACK port delete octavia-lb-vrrp-$port_id
    done
}

os_octavia_lb_remove()
{
    local lb_name=$@
    local lb_id=$($OPENSTACK loadbalancer list | grep " $lb_name " | awk '{print $2}' | tr -d '\n')

    if [ -z "$lb_id" ] ; then
        echo "$lb_name is not found"
        return 0
    fi

    os_octavia_port_remove $lb_id
    $OPENSTACK loadbalancer delete $lb_id --cascade
}

os_octavia_lb_fix()
{
    local lb_nameid=$1

    lb_id=$($OPENSTACK loadbalancer show $lb_nameid -f json | jq -r .id)
    if [ -n "$lb_id" ] ; then
        /usr/bin/mariadb -u root -D octavia -e "update load_balancer set provisioning_status='ERROR' where id='$lb_id'"
        echo "Fixing load balancer... $lb_id"
        $OPENSTACK loadbalancer failover $lb_id --wait
    fi
}

os_octavia_lb_show_instance()
{
    local lb_nameid=$1

    amphora_id=$($OPENSTACK loadbalancer amphora list --loadbalancer $lb_nameid -f json | jq -r .[0].id)
    if [ -n "$amphora_id" ] ; then
        instance_id=$($OPENSTACK loadbalancer amphora show $amphora_id -f json | jq -r .compute_id)
        $OPENSTACK server show $instance_id
    fi
}

os_ec2_credentials_create()
{
    local user=$1
    local project=$2
    [ "x$project" != "x" ] || project=$user
    $OPENSTACK ec2 credentials create --user $user --project $project
}

os_ec2_credentials_delete()
{
    $OPENSTACK ec2 credentials delete --user $1 $2
}

os_access_key_list()
{
    $OPENSTACK ec2 credentials list --user $1 -c Access -f value
}

os_ec2_credentials_list()
{
    $OPENSTACK ec2 credentials list --user $1 -c Access -c Secret
}

os_s3_cmd_by_name()
{
    local user=$1
    shift 1
    local keys=$keys
    [ "x$keys" != "x" ] || keys="$($OPENSTACK ec2 credentials list --user $user -c Access -c Secret -f value | head -n 1)"
    local endpoint=$(cat $EP_SNAPSHOT | grep object-store.*public | awk '{print $5}' | awk -F'/' '{print $3}')
    local host=$(echo $endpoint | awk -F':' '{print $1}')

    if [ -n "$keys" ] ; then
        /usr/bin/s3cmd --no-ssl --host=$endpoint --host-bucket=$host --access_key=$(echo $keys | awk '{print $1}') --secret_key=$(echo $keys | awk '{print $2}') $*
    else
        echo "please create ec2 key for user '$user' first"
    fi
}

os_s3_list_all()
{
    local user=$1
    os_s3_cmd_by_name $user la
}

os_s3_list()
{
    local user=$1
    local path=$2
    os_s3_cmd_by_name $user ls s3://${path#s3://}
}

os_s3_bucket_create()
{
    local user=$1
    local path=$2
    os_s3_cmd_by_name $user mb s3://${path#s3://}
}

os_s3_bucket_remove()
{
    local user=$1
    local path=$2
    os_s3_cmd_by_name $user rb s3://${path#s3://}
}

os_s3_bucket_quota()
{
    local user=$1
    local path=$2
    local size=$3
    local objs=$4
    local params=
    for uid in $(radosgw-admin user list | jq -r .[]) ; do
        if [ "$uid" = "$user" ] ; then
            params="--uid=$user"
            break
        elif [ "$(radosgw-admin user info --uid=$uid | jq -r ".display_name")" = "$user" ] ; then
            params="--uid=$uid"
            break
        fi
    done
    [ "x$path" = "x" ] || params+=" --bucket=$path"
    radosgw-admin quota set $params --max-size=${size:--1} --max-objects=${objs:--1}
    radosgw-admin quota enable --quota-scope=bucket $params
}

os_s3_bucket_stats()
{

    local user=$1
    local path=$2
    local params=
    for uid in $(radosgw-admin user list | jq -r .[]) ; do
        if [ "$uid" = "$user" ] ; then
            params="--uid=$user"
            break
        elif [ "$(radosgw-admin user info --uid=$uid | jq -r ".display_name")" = "$user" ] ; then
            params="--uid=$uid"
            break
        fi
    done
    [ "x$path" = "x" ] || params+=" --bucket=$path"
    radosgw-admin bucket stats $params
}

os_s3_bucket_setpolicy()
{

    local user=$1
    local path=$2
    local effect=$3
    local ip=$4
    local s3_policy=$(mktemp -u /tmp/s3_policy_XXXX.json)
    cat >$s3_policy <<EOF
{
    "Version": "2012-10-17",
    "Id": "IP_Filter_Policy",
    "Statement": [
        {
            "Sid": "Allow/Deny List and GET actions from source IP (range)",
            "Effect": "$effect",
            "Principal": "*",
            "Action": ["s3:ListBucket", "s3:GetObject"],
            "Resource": ["*/*"],
            "Condition": {
                "IpAddress": {
                    "aws:SourceIp": "$ip"
                }
            }
        }
    ]
}
EOF
    os_s3_cmd_by_name $user setpolicy $s3_policy s3://${path#s3://}
    rm -f ${s3_policy:-/tmp/UNSPECIFIED}
}

os_s3_bucket_info()
{
    local user=$1
    local path=$2
    os_s3_cmd_by_name $user info s3://${path#s3://}
}

os_s3_object_put()
{
    local user=$1
    local file=$2
    local path=$3
    os_s3_cmd_by_name $user put $file s3://${path#s3://}
}

os_s3_object_get()
{
    local user=$1
    local path=$2
    local file=$3
    os_s3_cmd_by_name $user get s3://${path#s3://} $file
}

os_s3_object_delete()
{
    local user=$1
    local path=$2
    os_s3_cmd_by_name $user del s3://${path#s3://}
}

# The S3 front door: one address on the customer network that reaches RGW's S3 port and
# nothing else (cubecos#2508). It is built the way the app framework reaches the management
# network: a network of its own holds an Octavia load balancer, one router joins that network
# to the customer network and a second to the management network, and the load balancer's
# address is a floating IP from the customer network. Every piece is an OpenStack resource in
# the project s3-front-door, so a network commit or an upgrade leaves it alone.
#
# The load balancer forwards to each RGW, never to the VIP: haproxy behind the VIP shows RGW
# the controller's address for every caller, so RGW could not tell a caller from outside,
# which arrives as the management router's address, from one inside.
S3FD_PROJECT=s3-front-door
S3FD_TAG=cube-s3-front-door
S3FD_SERVICE=s3-front-door
S3FD_CIDR=100.127.254.0/24
S3FD_GATEWAY=100.127.254.1
S3FD_POOL=start=100.127.254.2,end=100.127.254.253
S3FD_MGMT_HOP=100.127.254.254
S3FD_PORT=8888
S3FD_WAIT=600
S3FD_DATA_TIMEOUT=600000
S3FD_LOCK=/run/s3_front_door.lock
S3FD_FAILOVER_MARK=/etc/appliance/state/s3_front_door_failover

# Run a list and echo the one id it answers. rc 1 when it answers none, 2 when it fails or
# answers several, since a name that matches twice cannot be acted on.
_s3fd_one()
{
    local ids
    ids=$("$@") || return 2
    case $(printf '%s' "$ids" | grep -c .) in
        0) return 1 ;;
        1) echo $ids ; return 0 ;;
        *) return 2 ;;
    esac
}

# params:
# $1: an address
# $2: a CIDR
_s3fd_in_cidr()
{
    python3 -I -c 'import ipaddress,sys; sys.exit(0 if ipaddress.ip_address(sys.argv[1]) in ipaddress.ip_network(sys.argv[2], strict=False) else 1)' "$1" "$2"
}

# params:
# $1: a CIDR
# $2: a CIDR
_s3fd_overlap()
{
    python3 -I -c 'import ipaddress,sys; a,b=(ipaddress.ip_network(c, strict=False) for c in sys.argv[1:]); sys.exit(0 if a.version == b.version and a.overlaps(b) else 1)' "$1" "$2"
}

# Echo the external network that holds every address. rc 1 when no one network holds them
# all, 2 when the networks cannot be read.
# params:
# $1: the addresses, space separated
_s3fd_holding()
{
    local addrs=$1
    local nets net cidrs cidr addr held
    nets=$($OPENSTACK network list --external -f value -c ID) || return 2
    for net in $nets ; do
        cidrs=$($OPENSTACK subnet list --network $net -f value -c Subnet) || return 2
        held=0
        for addr in $addrs ; do
            for cidr in $cidrs ; do
                if _s3fd_in_cidr $addr $cidr ; then
                    held=$((held + 1))
                    break
                fi
            done
        done
        if [ $held -eq $(echo $addrs | wc -w) ] ; then
            echo $net
            return 0
        fi
    done
    return 1
}

# Echo one host route per address, through the hop to the management router, sorted.
# params:
# $1: the addresses, space separated
_s3fd_host_routes()
{
    local addr
    for addr in $1 ; do
        echo "destination=$addr/32,gateway=$S3FD_MGMT_HOP"
    done | sort
}

# Echo the customer network: the only external network that is not the management one, or
# among several the one marked default (openstack network set --default), or else the one the
# front door is already built on. rc 1 when there is none, 2 when the networks cannot be read,
# 3 when there are several and none of them is chosen.
# params:
# $1: the management network
# $2: the network the front door is built on, or empty
_s3fd_customer()
{
    local mgmt=$1
    local built_on=$2
    local candidates net
    candidates=$($OPENSTACK network list --external -f value -c ID) || return 2
    candidates=$(echo "$candidates" | grep -vx "$mgmt" | grep .)
    case $(printf '%s' "$candidates" | grep -c .) in
        0) return 1 ;;
        1) echo $candidates ; return 0 ;;
    esac
    local flag
    for net in $candidates ; do
        flag=$($OPENSTACK network show $net -f value -c is_default) || return 2
        if [ "$flag" = "True" ] ; then
            echo $net
            return 0
        fi
    done
    if [ -n "$built_on" ] && echo "$candidates" | grep -qx "$built_on" ; then
        echo $built_on
        return 0
    fi
    return 3
}

# Echo the front door project's id. Only a project carrying the front door's tag is its own,
# so a project someone else named s3-front-door is never touched. rc 1 when there is none, 2
# when it cannot be read.
_s3fd_project()
{
    _s3fd_one $OPENSTACK project list --domain default --tags $S3FD_TAG -f value -c ID
}

# params:
# $1: the load balancer
_s3fd_wait_active()
{
    local lb=$1
    local waited=0 status
    while [ $waited -lt $S3FD_WAIT ] ; do
        status=$($OPENSTACK loadbalancer show $lb -f value -c provisioning_status 2>/dev/null)
        case "$status" in
            ACTIVE) return 0 ;;
            ERROR) return 1 ;;
        esac
        sleep 5
        waited=$((waited + 5))
    done
    return 1
}

# params:
# $1: the load balancer
_s3fd_delete_lb()
{
    local lb=$1
    local waited=0 ids
    $OPENSTACK loadbalancer delete --cascade $lb || return 1
    # Only a list that answers without it proves it gone; a failed lookup proves nothing.
    while [ $waited -lt $S3FD_WAIT ] ; do
        if ids=$($OPENSTACK loadbalancer list -f value -c id) && ! echo "$ids" | grep -qx "$lb" ; then
            return 0
        fi
        sleep 5
        waited=$((waited + 5))
    done
    return 1
}

# Echo the catalogue's service id for the front door. rc 1 when there is none.
_s3fd_service()
{
    local rows
    rows=$($OPENSTACK service list -f value -c ID -c Type) || return 2
    _s3fd_one awk -v type=$S3FD_SERVICE '$2 == type {print $1}' <<< "$rows"
}

_s3fd_catalogue_remove()
{
    local service rc endpoints endpoint
    service=$(_s3fd_service) ; rc=$?
    [ $rc -eq 1 ] && return 0
    [ $rc -eq 0 ] || return 1
    endpoints=$($OPENSTACK endpoint list --service $service -f value -c ID) || return 1
    for endpoint in $endpoints ; do
        $OPENSTACK endpoint delete $endpoint || return 1
    done
    $OPENSTACK service delete $service
}

# Leave the catalogue with one entry for the front door: public, in the region, at the URL.
# params:
# $1: region
# $2: the front door's URL
_s3fd_catalogue_set()
{
    local region=$1
    local url=$2
    local service rc endpoints keep endpoint
    service=$(_s3fd_service) ; rc=$?
    if [ $rc -eq 1 ] ; then
        service=$($OPENSTACK service create --name $S3FD_SERVICE --description "S3 front door" -f value -c id $S3FD_SERVICE) || return 1
    elif [ $rc -ne 0 ] ; then
        return 1
    fi
    endpoints=$($OPENSTACK endpoint list --service $service -f json) || return 1
    keep=$(echo "$endpoints" | jq -r --arg region "$region" 'first(.[] | select(.Interface == "public" and .Region == $region) | .ID) // empty')
    if [ -n "$keep" ] ; then
        $OPENSTACK endpoint set --url $url $keep || return 1
    else
        $OPENSTACK endpoint create --region $region $S3FD_SERVICE public $url >/dev/null || return 1
    fi
    for endpoint in $(echo "$endpoints" | jq -r --arg keep "$keep" '.[] | select(.ID != $keep) | .ID') ; do
        $OPENSTACK endpoint delete $endpoint || return 1
    done
}

# Make a router of the project, or find it, with its gateway on a network. Echo its id.
# params:
# $1: project
# $2: name
# $3: the network of its gateway
_s3fd_router()
{
    local project=$1
    local name=$2
    local gateway=$3
    local router rc
    router=$(_s3fd_one $OPENSTACK router list --project $project --name $name -f value -c ID) ; rc=$?
    if [ $rc -eq 1 ] ; then
        router=$($OPENSTACK router create --project $project $name -f value -c id) || return 1
    elif [ $rc -ne 0 ] ; then
        return 1
    fi
    local shown
    shown=$($OPENSTACK router show $router -f json) || return 1
    if [ "$(echo "$shown" | jq -r '.external_gateway_info.network_id // empty')" != "$gateway" ] ; then
        $OPENSTACK router set --external-gateway $gateway $router || return 1
    fi
    echo $router
}

# Remove everything the front door made, the catalogue entry first so no one is sent to an
# address that is going away.
os_s3_front_door_remove()
{
    local project rc ids id
    _s3fd_catalogue_remove || return 1
    project=$(_s3fd_project) ; rc=$?
    [ $rc -eq 1 ] && return 0
    [ $rc -eq 0 ] || return 1
    ids=$($OPENSTACK floating ip list --project $project -f value -c ID) || return 1
    for id in $ids ; do
        $OPENSTACK floating ip delete $id || return 1
    done
    ids=$($OPENSTACK loadbalancer list --project $project -f value -c id) || return 1
    for id in $ids ; do
        _s3fd_delete_lb $id || return 1
    done
    $HEX_SDK os_purge_project -y $project
}

# Build the front door, or repair it, and list it in the catalogue. Remove it when the cloud
# has no customer network to put it on. A cloud that cannot be read is left as it is. One sync
# runs at a time: cluster_start and cron both call it, and two at once would build two doors.
# params:
# $1: the addresses RGW answers S3 on, on the management network, comma separated
# $2: region
os_s3_front_door_sync()
{
    if [ $# -ne 2 ] ; then
        echo "usage: $0 ${FUNCNAME[0]} <s3 address>[,<s3 address>...] <region>"
        return 1
    fi
    (
        flock -n 9 || { log_info "s3 front door: a sync is already running" ; exit 0 ; }
        _s3fd_sync "$@"
    ) 9>$S3FD_LOCK
}

# params:
# $1: the addresses RGW answers S3 on, comma separated
# $2: region
_s3fd_sync()
{
    local rgws=$(echo ${1//,/ } | tr ' ' '\n' | grep . | sort -u | xargs)
    local region=$2
    if [ -z "$rgws" ] ; then
        log_error "s3 front door: no S3 address given"
        return 1
    fi

    local rc mgmt project built_on= customer router cidr cidrs
    mgmt=$(_s3fd_holding "$rgws") ; rc=$?
    if [ $rc -eq 1 ] ; then
        log_warning "s3 front door: no external network holds $rgws, removing the front door"
        os_s3_front_door_remove
        return
    elif [ $rc -ne 0 ] ; then
        log_error "s3 front door: the external networks cannot be read"
        return 1
    fi

    project=$(_s3fd_project) ; rc=$?
    [ $rc -le 1 ] || { log_error "s3 front door: project $S3FD_PROJECT cannot be read" ; return 1 ; }
    if [ -n "$project" ] ; then
        router=$(_s3fd_one $OPENSTACK router list --project $project --name s3fd-customer -f value -c ID) ; rc=$?
        [ $rc -le 1 ] || return 1
        if [ -n "$router" ] ; then
            built_on=$($OPENSTACK router show $router -f json) || return 1
            built_on=$(echo "$built_on" | jq -r '.external_gateway_info.network_id // empty')
        fi
    fi

    customer=$(_s3fd_customer $mgmt "$built_on") ; rc=$?
    case $rc in
        0) ;;
        1)
            log_info "s3 front door: no customer network apart from the management one, removing the front door"
            os_s3_front_door_remove
            return ;;
        3)
            log_warning "s3 front door: several customer networks and none marked default, removing the front door"
            os_s3_front_door_remove
            return ;;
        *)
            log_error "s3 front door: the external networks cannot be read"
            return 1 ;;
    esac

    cidrs=$($OPENSTACK subnet list --network $mgmt -f value -c Subnet) || return 1
    cidrs="$cidrs $($OPENSTACK subnet list --network $customer -f value -c Subnet)" || return 1
    for cidr in $cidrs ; do
        if _s3fd_overlap $S3FD_CIDR $cidr ; then
            log_error "s3 front door: $S3FD_CIDR overlaps $cidr"
            return 1
        fi
    done

    if [ -n "$built_on" ] && [ "$built_on" != "$customer" ] ; then
        log_info "s3 front door: the customer network changed, building it again"
        os_s3_front_door_remove || return 1
        project=
    fi
    if [ -z "$project" ] ; then
        project=$($OPENSTACK project create --domain default --description "S3 front door" --tag $S3FD_TAG $S3FD_PROJECT -f value -c id) || {
            log_error "s3 front door: project $S3FD_PROJECT cannot be made, or the name is taken"
            return 1
        }
    fi
    $OPENSTACK role add --project $project --user admin --user-domain default admin || {
        log_error "s3 front door: admin of the default domain cannot be given the admin role on $S3FD_PROJECT"
        return 1
    }

    local net subnet customer_router mgmt_router hop lb listener pool vip fip routes route
    local route_args=()
    routes=$(_s3fd_host_routes "$rgws")
    for route in $routes ; do
        route_args+=(--host-route $route)
    done
    net=$(_s3fd_one $OPENSTACK network list --project $project --name s3fd-net -f value -c ID) ; rc=$?
    if [ $rc -eq 1 ] ; then
        net=$($OPENSTACK network create --project $project s3fd-net -f value -c id) || return 1
    elif [ $rc -ne 0 ] ; then
        return 1
    fi
    subnet=$(_s3fd_one $OPENSTACK subnet list --project $project --network $net --name s3fd-subnet -f value -c ID) ; rc=$?
    if [ $rc -eq 1 ] ; then
        subnet=$($OPENSTACK subnet create --project $project --network $net --subnet-range $S3FD_CIDR \
            --gateway $S3FD_GATEWAY --allocation-pool $S3FD_POOL \
            "${route_args[@]}" s3fd-subnet -f value -c id) || return 1
    elif [ $rc -ne 0 ] ; then
        return 1
    else
        local shown
        shown=$($OPENSTACK subnet show $subnet -f json) || return 1
        shown=$(echo "$shown" | jq -r '.host_routes[] | "destination=\(.destination),gateway=\(.nexthop)"' | sort)
        if [ "$shown" != "$routes" ] ; then
            # Marked before the change, so a sync that stops after it still fails over next time.
            touch $S3FD_FAILOVER_MARK || return 1
            $OPENSTACK subnet set --no-host-route "${route_args[@]}" $subnet || return 1
        fi
    fi

    customer_router=$(_s3fd_router $project s3fd-customer $customer) || return 1
    local joined
    joined=$($OPENSTACK port list --router $customer_router --network $net -f value -c ID) || return 1
    if [ -z "$joined" ] ; then
        $OPENSTACK router add subnet $customer_router $subnet || return 1
    fi
    mgmt_router=$(_s3fd_router $project s3fd-mgmt $mgmt) || return 1
    hop=$(_s3fd_one $OPENSTACK port list --project $project --network $net --name s3fd-mgmt-hop -f value -c ID) ; rc=$?
    if [ $rc -eq 1 ] ; then
        hop=$($OPENSTACK port create --project $project --network $net \
            --fixed-ip subnet=$subnet,ip-address=$S3FD_MGMT_HOP s3fd-mgmt-hop -f value -c id) || return 1
    elif [ $rc -ne 0 ] ; then
        return 1
    fi
    joined=$($OPENSTACK port show $hop -f value -c device_id) || return 1
    if [ "$joined" != "$mgmt_router" ] ; then
        $OPENSTACK router add port $mgmt_router $hop || return 1
    fi

    lb=$(_s3fd_one $OPENSTACK loadbalancer list --project $project --name s3fd-lb -f value -c id) ; rc=$?
    [ $rc -le 1 ] || return 1
    local status=
    [ -z "$lb" ] || status=$($OPENSTACK loadbalancer show $lb -f value -c provisioning_status) || return 1
    if [ "$status" = "ERROR" ] ; then
        log_warning "s3 front door: load balancer s3fd-lb is in ERROR, making it again"
        _s3fd_delete_lb $lb || return 1
        lb=
    fi
    if [ -z "$lb" ] ; then
        lb=$($OPENSTACK loadbalancer create --project $project --name s3fd-lb --vip-subnet-id $subnet -f value -c id) || return 1
        rm -f $S3FD_FAILOVER_MARK
    fi
    _s3fd_wait_active $lb || { log_error "s3 front door: load balancer s3fd-lb is not active" ; return 1 ; }
    # The amphora takes the subnet's routes when its address is plugged, so a changed route
    # reaches it only through a failover.
    if [ -f $S3FD_FAILOVER_MARK ] ; then
        log_info "s3 front door: routes to S3 changed, failing s3fd-lb over to take them"
        $OPENSTACK loadbalancer failover $lb || return 1
        _s3fd_wait_active $lb || { log_error "s3 front door: load balancer s3fd-lb is not active after its failover" ; return 1 ; }
        rm -f $S3FD_FAILOVER_MARK
    fi
    listener=$(_s3fd_one $OPENSTACK loadbalancer listener list --loadbalancer $lb --name s3fd-listener -f value -c id) ; rc=$?
    if [ $rc -eq 1 ] ; then
        listener=$($OPENSTACK loadbalancer listener create --name s3fd-listener --protocol TCP --protocol-port $S3FD_PORT \
            --timeout-client-data $S3FD_DATA_TIMEOUT --timeout-member-data $S3FD_DATA_TIMEOUT $lb -f value -c id) || return 1
        _s3fd_wait_active $lb || return 1
    elif [ $rc -ne 0 ] ; then
        return 1
    else
        # The same idle limit as haproxy-ha's radosgw_proxy, so a slow S3 answer is not cut.
        local timeouts
        timeouts=$($OPENSTACK loadbalancer listener show $listener -f json) || return 1
        if [ "$(echo "$timeouts" | jq -r '"\(.timeout_client_data) \(.timeout_member_data)"')" != "$S3FD_DATA_TIMEOUT $S3FD_DATA_TIMEOUT" ] ; then
            $OPENSTACK loadbalancer listener set --timeout-client-data $S3FD_DATA_TIMEOUT \
                --timeout-member-data $S3FD_DATA_TIMEOUT $listener || return 1
            _s3fd_wait_active $lb || return 1
        fi
    fi
    pool=$(_s3fd_one $OPENSTACK loadbalancer pool list --loadbalancer $lb -f value -c id) ; rc=$?
    if [ $rc -eq 1 ] ; then
        pool=$($OPENSTACK loadbalancer pool create --name s3fd-pool --listener $listener --protocol TCP --lb-algorithm SOURCE_IP -f value -c id) || return 1
        _s3fd_wait_active $lb || return 1
    elif [ $rc -ne 0 ] ; then
        return 1
    fi
    local monitor
    monitor=$($OPENSTACK loadbalancer pool show $pool -f json) || return 1
    if [ -z "$(echo "$monitor" | jq -r '.healthmonitor_id // empty')" ] ; then
        $OPENSTACK loadbalancer healthmonitor create --name s3fd-monitor --delay 5 --timeout 5 \
            --max-retries 2 --type TCP $pool >/dev/null || return 1
        _s3fd_wait_active $lb || return 1
    fi
    local members member rgw wanted
    wanted=$(echo $rgws | tr ' ' '\n' | jq -R . | jq -sc .)
    members=$($OPENSTACK loadbalancer member list $pool -f json) || return 1
    for member in $(echo "$members" | jq -r --argjson wanted "$wanted" '.[] | select(.address as $a | $wanted | index($a) | not) | .id') ; do
        $OPENSTACK loadbalancer member delete $pool $member || return 1
        _s3fd_wait_active $lb || return 1
    done
    for rgw in $rgws ; do
        if ! echo "$members" | jq -e --arg rgw "$rgw" 'any(.[]; .address == $rgw)' >/dev/null ; then
            $OPENSTACK loadbalancer member create --name s3-$rgw --address $rgw --protocol-port $S3FD_PORT $pool >/dev/null || return 1
            _s3fd_wait_active $lb || return 1
        fi
    done

    vip=$($OPENSTACK loadbalancer show $lb -f value -c vip_port_id) || return 1
    fip=$($OPENSTACK floating ip list --port $vip -f value -c "Floating IP Address") || return 1
    if [ -z "$fip" ] ; then
        local free
        free=$($OPENSTACK floating ip list --project $project --network $customer -f json) || return 1
        free=$(echo "$free" | jq -r 'first(.[] | select(.Port == null) | "\(.ID) \(."Floating IP Address")") // empty')
        if [ -n "$free" ] ; then
            $OPENSTACK floating ip set --port $vip ${free%% *} || return 1
            fip=${free#* }
        else
            fip=$($OPENSTACK floating ip create --project $project --port $vip $customer -f value -c floating_ip_address) || return 1
        fi
    fi

    _s3fd_catalogue_set $region "http://$fip:$S3FD_PORT" || return 1
    log_info "s3 front door: http://$fip:$S3FD_PORT reaches $rgws on $S3FD_PORT"
}

os_heat_service_clean()
{
    /usr/bin/heat-manage service clean
}

os_manila_share_remove()
{
    local project=$1
    local share=$2

    local share_id=$($OPENSTACK share list --project $project -f json | jq -r '.[] | select(.Name=='\"$share\"') | .ID')

    $OPENSTACK share set --status available $share_id
    $OPENSTACK share delete --force --wait $share_id
}

# Delete host $1's $2 service rows, one per share backend (<host>@<backend>). Manila has no
# API to delete a service, so the rows go through the database.
os_manila_service_remove()
{
    local host=$1
    local binary=$2
    local services ids id
    services=$($OPENSTACK share service list --binary $binary -f value -c ID -c Host) || return 1
    ids=$(echo "$services" | awk -v h="$host" '$2 == h || index($2, h "@") == 1 { print $1 }')
    for id in $ids ; do
        /usr/bin/mariadb -u root -D manila -e "delete from services where id = '$id'" || return 1
        echo "deleted $binary service $id of $host"
    done
}

# params:
# $1: file dir (required)
# $2: file name  (required)
os_manila_image_import()
{
    local dir=$1
    local file=$2

    # Delete only the old images no server boots from. A share server's disk is
    # an RBD clone of its image, and glance either refuses to delete that image
    # or moves it to the RBD trash and reports it deleted. Tag only the images
    # imported here, then rename each old survivor and take its service tag
    # off: Manila selects by name and cannot boot a new share server when more
    # than one image shares it. Mark survivors retired so the next import
    # deletes them once no share server uses them. If nothing new was imported,
    # leave the survivors' names and tags alone.
    local olds=$($OPENSTACK image list -f value --property name=manila-service-image -c ID)
    local retired=$($OPENSTACK image list -f value --tag manila-service-image-retired -c ID)
    local id servers unused=""
    for id in $olds $retired ; do
        # keep the image when its servers cannot be listed
        servers=$($OPENSTACK server list --all-projects --image $id -f value -c ID) || continue
        [ -n "$servers" ] || unused="$unused $id"
    done
    if [ -n "$unused" ] ; then
        $OPENSTACK image delete $unused || echo "Could not delete every unused old manila-service-image; keeping the rest"
    fi
    os_image_import $dir $file manila-service-image "--visibility private" || return 1
    local news=$($OPENSTACK image list -f value --property name=manila-service-image -c ID | grep -vxF "$olds")
    [ -n "$news" ] || return 1
    local rc=0
    for id in $news ; do
        $OPENSTACK image set --tag manila-service-image $id || { echo "Failed to tag manila-service-image $id" ; rc=1 ; }
    done
    for id in $($OPENSTACK image list -f value --property name=manila-service-image -c ID | grep -xF "$olds") ; do
        $OPENSTACK image set --name manila-service-image-${id:0:8} --tag manila-service-image-retired $id &&
            $OPENSTACK image unset --tag manila-service-image $id || { echo "Failed to retire old manila-service-image $id" ; rc=1 ; }
    done
    return $rc
}

os_manila_init()
{
    if ! is_control_node ; then
        return 0
    fi

    local flavor_id=$($OPENSTACK flavor list --all -f value -c ID | grep 653443)
    local tenant_type_id=$(manila type-list | awk '/ tenant_share_type /{print $2}')
    #local global_type_id=$(manila type-list | awk '/ global_share_type /{print $2}')

    if [ -z "$flavor_id" ] ; then
        $OPENSTACK flavor create --id 653443 --ram 1024 --disk 0 --vcpus 1 --private m1.manila
    fi

    if [ -z "$tenant_type_id" ] ; then
        manila type-create --snapshot_support true --create_share_from_snapshot_support true tenant_share_type true
    fi

    #if [ -z "$global_type_id" ] ; then
    #    manila type-create --snapshot_support true --create_share_from_snapshot_support true global_share_type false
    #fi
}

MANILA_SVC_NET=manila_service_network

# Delete all but the oldest manila_service_network (converge to exactly one,
# never zero). Echoes the surviving id.
os_manila_service_network_dedup()
{
    local oldest ids id
    ids=$($OPENSTACK network list --name $MANILA_SVC_NET -f value -c ID)
    oldest=$(for id in $ids ; do
                echo "$($OPENSTACK network show $id -f value -c created_at) $id"
             done | sort | head -1 | awk '{print $2}')
    for id in $ids ; do
        [ "$id" = "$oldest" ] && continue
        $OPENSTACK port list --network $id -f value -c ID | xargs -i $OPENSTACK port delete {} 2>/dev/null
        $OPENSTACK network delete $id 2>/dev/null
    done
    echo "$oldest"
}

# ExecStartPre for openstack-manila-share: the first compute node ensures exactly
# one service network before the daemon's workers start; other nodes no-op
# (master-first ordering covers them, so no peer wait). See #1195.
os_manila_service_network_ensure()
{
    is_first_compute_node || return 0
    # Wait for the OVN NB (pacemaker VIP:6641) before writing to neutron: an
    # early write's SG lands without a port group. systemd retries on failure.
    timeout 5 ovsdb-client list-dbs tcp:$(shared_ip):6641 >/dev/null 2>&1 || return 1
    local count i
    # Converge to exactly one: create, then dedup + settle-verify (a create that
    # times out on the client can still land, so don't trust its exit code).
    count=$($OPENSTACK network list --name $MANILA_SVC_NET -f value -c ID 2>/dev/null | grep -c .)
    [ "$count" -gt 1 ] && os_manila_service_network_dedup >/dev/null
    [ "$count" -eq 0 ] && $OPENSTACK network create $MANILA_SVC_NET >/dev/null 2>&1
    for i in 1 2 3 ; do
        sleep 3
        count=$($OPENSTACK network list --name $MANILA_SVC_NET -f value -c ID 2>/dev/null | grep -c .)
        [ "$count" -gt 1 ] && os_manila_service_network_dedup >/dev/null
    done
    count=$($OPENSTACK network list --name $MANILA_SVC_NET -f value -c ID 2>/dev/null | grep -c .)
    [ "$count" -eq 1 ] && return 0
    echo "$MANILA_SVC_NET: not exactly one after converge (count=$count) — retry" >&2
    return 1
}

# Create/prune one Manila share type per additional Cinder volume type
# Manila should serve as a generic-driver backend.
#
# params:
# $1: space-separated list of currently-configured additional Cinder
#     volume-type names (already filtered of empty/reserved entries by
#     the caller)
os_manila_backend_types_init()
{
    local configured_types="$1"

    if ! is_control_node ; then
        return 0
    fi

    # bind the pre-existing default share type to the default backend
    # explicitly, so it can no longer be scheduled onto any additional
    # backend below (idempotent -- harmless to set on every call)
    manila type-key tenant_share_type set share_backend_name=GENERIC

    # create: idempotent check-then-create, same shape as os_volume_type_create
    # (types are listed through the osc plugin: the legacy manila shell has no
    # -f/-c, so a `manila type-list -f value -c Name` printed nothing at all)
    for vt in $configured_types ; do
        if ! $OPENSTACK share type list -f value -c Name | grep -qx "$vt" ; then
            manila type-create --snapshot_support true --create_share_from_snapshot_support true "$vt" true
            manila type-key "$vt" set share_backend_name="$vt"
        fi
    done

    # prune: delete the types created above that are no longer configured,
    # unless shares still reference them (refuse-if-in-use, mirrors
    # cinder_is_volume_type_in_use). Only types whose share_backend_name is
    # their own name are ours (older releases set it the same way); share
    # types an admin created are left alone
    local types_json owned_types=""
    if types_json=$($OPENSTACK share type list -f json) ; then
        owned_types=$(printf '%s' "$types_json" | jq -r '
            if type == "array" then .[] |
                select(((."Required Extra Specs" // {}) + (."Optional Extra Specs" // {})).share_backend_name == .Name) | .Name
            else error("expected array") end' 2>/dev/null) || owned_types=""
    fi
    for existing in $owned_types ; do
        if echo " $configured_types " | grep -q " $existing " ; then
            continue
        fi

        if $OPENSTACK share list --all-projects --share-type "$existing" -f value -c ID | grep -q . ; then
            echo "skip delete: share type $existing still has shares"
            continue
        fi

        manila type-delete "$existing"
    done
}

os_ironic_deploy_kernel_import()
{
    local kernel=$1/$2

    local okernel=$($OPENSTACK image list -f value --property name=deploy.kernel -c ID)
    if [ -n "$okernel" ] ; then
        $OPENSTACK image delete $okernel 2>/dev/null
    fi

    openstack image create --disk-format raw --file $kernel --public deploy.kernel || return 1
    cp -f $kernel /tftpboot/deploy.kernel
}

os_ironic_deploy_initramfs_import()
{
    local initramfs=$1/$2

    local oinitrd=$($OPENSTACK image list -f value --property name=deploy.initrd -c ID)
    if [ -n "$oinitrd" ] ; then
        $OPENSTACK image delete $oinitrd 2>/dev/null
    fi

    openstack image create --disk-format raw --file $initramfs --public deploy.initrd || return 1
    cp -f $initramfs /tftpboot/deploy.initrd
}

# The flat external network ironic cleans, deploys and inspects on: the first one neutron
# lists. config_ironic.cpp writes it into [neutron] cleaning_network, and
# os_ironic_config_sync checks against it; printed without a newline for HexUtilPOpen().
os_ironic_flat_network()
{
    $OPENSTACK network list --provider-network-type flat --external -f json | jq -j '.[0].Name // empty'
}

# dnsmasq's DHCP settings for the nodes it answers, those under introspection: the flat
# external network's subnet (the network os_ironic_flat_network names), its first
# allocation pool as the range, its gateway, and its dns servers when it has any.
# config_ironic.cpp's WriteDhcpTftpConfig() appends them to dnsmasq.conf. There are no
# dhcp-host pins: neutron's OVN DHCP serves a deployed node's port its own address, and
# ironic-inspector's dnsmasq PXE filter keeps dnsmasq away from every other MAC.
os_ironic_flat_dhcp_config()
{
    local subnet=$($OPENSTACK network list --provider-network-type flat --external -f json | jq -r '.[0].Subnets[0] // empty')
    [ -n "$subnet" ] || return 0
    local info=$($OPENSTACK subnet show $subnet -f json)
    echo "$info" | jq -r '.allocation_pools[0] // empty | "dhcp-range=\(.start),\(.end)"'
    echo "$info" | jq -r '.gateway_ip // empty | "dhcp-option=3,\(.)"'
    # dnsmasq rejects the whole file over an empty "dhcp-option=6," ("bad IP address"),
    # which takes TFTP down with DHCP. A subnet with no dns_nameservers gets no option 6:
    # with port=0 dnsmasq does not advertise itself as DNS either. A subnet with no
    # gateway gets no option 3, for the same reason.
    echo "$info" | jq -r 'select(.dns_nameservers | length > 0) | "dhcp-option=6," + (.dns_nameservers | join(","))'
}

# The reconciler for a flat network or subnet created or changed after the last ironic
# commit, run by cron every three minutes while ironic.deploy.server is on. hex_config
# writes both files whole on every commit -- cleaning_network from
# os_ironic_flat_network, dnsmasq.conf with os_ironic_flat_dhcp_config -- so in steady
# state this changes nothing and restarts nothing.
os_ironic_config_sync()
{
    local ironic=/etc/ironic/ironic.conf
    local dhcp=/etc/ironic-inspector/dnsmasq.conf

    local name=$(os_ironic_flat_network)
    [ -n "$name" ] || return 0

    if ! grep -qx "cleaning_network = $name" $ironic ; then
        sed -i "/^cleaning_network /s/=.*$/= $name/" $ironic
        systemctl restart openstack-ironic-conductor
    fi

    cp -f $dhcp $dhcp.prev
    $HEX_CFG init_ironic_dhcp_config
    if ! cmp -s $dhcp $dhcp.prev ; then
        rm -f /var/lib/dnsmasq/dnsmasq.leases
        systemctl restart openstack-ironic-inspector-dnsmasq
    fi
}

os_instance_list()
{
    local tenant=$1
    readarray instane_name_array <<<"$($OPENSTACK server list --project $tenant -f value -c Name)"
    declare -p instane_name_array > /dev/null
    local len=${#instane_name_array[@]}
    for (( i=0 ; i<$len ; i++ )) ; do
        echo ${instane_name_array[$i]}
    done
}

# Instances whose running domain still exposes vmx/svm to the guest. Those
# guests load kvm_intel/kvm_amd, and that module cannot online vCPUs hot-added
# after a live migration until it is reloaded. A domain keeps the CPU features
# it booted with -- live migration carries them across -- so this clears only
# when the instance is rebooted.
os_instance_nested_virt_list()
{
    local d feat host
    host=$(hostname)
    for d in $(virsh list --name 2>/dev/null) ; do
        feat=$(virsh dumpxml $d 2>/dev/null | grep -cE "name='(vmx|svm)'")
        [ "$feat" -gt 0 ] || continue
        echo "$host $d $(virsh domuuid $d 2>/dev/null)"
    done
}

os_instance_id_list()
{
    local tenant=$1
    if [ "$VERBOSE" == "1" ] ; then
        readarray instane_id_array <<<"$($OPENSTACK server list --project $tenant -f value -c Name -c ID)"
    else
        readarray instane_id_array <<<"$($OPENSTACK server list --project $tenant -f value -c ID)"
    fi
    declare -p instane_id_array > /dev/null
    local len=${#instane_id_array[@]}
    for (( i=0 ; i<$len ; i++ )) ; do
        echo ${instane_id_array[$i]}
    done
}

os_instance_list_for_project_long_run()
{
    local projects=$($OPENSTACK project list --domain default -f value | grep -v service)

    local o="{"
    for id in $(echo "$projects" | awk '{print $1}') ; do
        local name=$(echo "$projects" | grep $id | awk '{print $2}')
        # Pass the id: the client tries a name as an id first, which keystone
        # logs as ProjectNotFound on every run.
        local list=$($OPENSTACK server list --long -f json --project $id)
        o="$o \"$name\": $list,"
    done
    o="$o \"service\": []}"
    echo "$o" | jq -c . > /tmp/instance_for_project.json
}

os_instance_list_for_project()
{
    if [ -f "/tmp/instance_for_project.json" ] ; then
        cat /tmp/instance_for_project.json
        return
    else
        echo "{}"
    fi
}

os_instance_list_for_miq_user()
{
    local miq_user=$1
    /usr/sbin/get_instances_by_user.py $miq_user | jq -c '[ .[] | {name,ems_ref} ]'
}

os_glance_export_sync()
{
    local rp=$1

    timeout 5 mountpoint -q -- $CEPHFS_STORE_DIR || return
    timeout 5 ls $CEPHFS_GLANCE_DIR 2>/dev/null || return
    os_instance_list_for_project_long_run
    os_instance_export_cleanup $CEPHFS_GLANCE_DIR $rp
}

os_instance_export_cleanup()
{
    local dir=$1
    local bak=$2

    for e in $(cd $dir && ls export-*.tar 2>/dev/null | awk -F'-' '{ for (i=1;i<=NF-2;i++){ printf $i"-" } ; printf "\n"}' | sort | uniq) ; do
        cd $dir && ls -tp | egrep -e "$e.*.tar" | tail -n +$((bak+1)) | xargs rm -f
    done
}

os_instance_export_list()
{
    local dir=$1

    local o="["
    for e in $(cd $dir && ls -lh export-*.tar | awk '{print $9","$5}') ; do
        local fname=$(echo $e | awk -F',' '{print $1}')
        local size=$(echo $e | awk -F',' '{print $2}')
        o="$o {\"fname\": \"$fname\", \"size\": \"$size\"},"
    done
    o="$o {}]"
    echo "$o" | jq -c .
}

os_instance_export()
{
    local tenant=$1
    local instance_name=$2
    local dir=$3
    local format=$4
    local ts=$(date +"%Y%m%d-%H%M%S")

    printf "[$(date +"%T")] fetching $instance_name disk information ... "
    local vm_id=$(os_get_instance_id_by_tenant_and_name $tenant $instance_name)
    if [ $(echo -n "$vm_id" | wc -c) -gt 36 ] ; then
        Error "Instance name $instance_name is not unique in project $tenant"
    elif [ "x$instance_name" = "x$vm_id" ] ; then
        instance_name=$($OPENSTACK server show $vm_id -f value -c name)
    fi

    local vid=$(echo $vm_id | cut -c 1-8)
    local ins_pre="export-$instance_name-$vid-$ts"
    readarray disks_array <<<"$($OPENSTACK server show $vm_id -f json -c attached_volumes | jq -r .attached_volumes[].id)"
    printf '%s\n' "done"

    declare -p disks_array > /dev/null
    len=${#disks_array[@]}
    for (( i=0 ; i<$len ; i++ )) ; do
        local vol_id=$(echo ${disks_array[$i]} | tr -d '\n')
        local img_file="$dir/$ins_pre-disk$i"
        printf "[$(date +"%T")] exporting $instance_name disk$i (volume: $vol_id)\n"

        if [ -n "$vol_id" ] ; then
            rbd -p cinder-volumes export "volume-$vol_id" "$img_file.raw"
            if [ $format = "vmdk" ] ; then
                printf "[$(date +"%T")] converting disk$i to vmdk format\n"
                qemu-img convert -p -f raw -O vmdk $img_file.raw $img_file.vmdk
                rm -f $img_file.raw
            fi
        else
            printf " ... disk $i is not a cinder volume. skip\n"
        fi
    done

    printf "[$(date +"%T")] saving to $dir/$ins_pre.tar ... "
    cd $dir && tar -cf $ins_pre.tar $ins_pre*
    printf '%s\n' "done"
    rm -f $dir/$ins_pre-disk*
}

os_instance_convert_image_stat()
{
    local check_status=$1
    local image_id=$2
    local instance_name=$3
    local dir=$4
    local format=$5
    local ts=$6
    local vid=$7

    if [ $check_status = "active" ] ; then
        printf ' %s\n' "done"
        os_instance_export_save $image_id $instance_name $dir $format $ts $vid
    else
        read -p "." -t 10
        check_status=$($OPENSTACK image show $image_id -f value -c status)
        os_instance_convert_image_stat $check_status $image_id $instance_name $dir $format $ts $vid
    fi
}

os_instance_export_save()
{
    local image_id=$1
    local instance_name=$2
    local dir=$3
    local format=$4
    local ts=$5
    local vid=$6

    local ins_pre="export-$instance_name-$vid-$ts"

    printf "[$(date +"%T")] download uploaded image to file $dir/$ins_pre-disk$i.raw ...\n"
    glance image-download --file $dir/$ins_pre-disk$i.raw --progress $image_id
    if [ $format = "vmdk" ] ; then
        printf "[$(date +"%T")] convert to $dir/$ins_pre-disk$i.vmdk ...\n"
        qemu-img convert -p -f raw -O vmdk $dir/$ins_pre-disk$i.raw $dir/$ins_pre-disk$i.vmdk
    fi
    printf "[$(date +"%T")] delete uploaded image ... "
    $OPENSTACK image delete $image_id
    if [ $format = "vmdk" ] ; then
        rm -rf $dir/$ins_pre-disk$i.raw
    fi
    printf '%s\n' "done"
}

# The os_mgr_port_* helpers query neutron over TCP, as the neutron user, on whichever
# node $host names -- os_nova_instance_ping runs them on a compute node against the
# VIP holder. That is why every such query passes --skip-ssl-verify-server-cert.
#
# The 11.4 client verifies the server certificate by default, and verifying means
# requiring TLS, which a 10.11 server does not offer: the connection fails with
# "SSL is required, but the server does not support it". Mid-roll, an upgraded compute
# querying a VIP holder that is not yet upgraded finds no port, and
# os_mgr_port_create then creates another one on every telegraf run, each taking an
# address from the tenant subnet. Without verification the client still uses TLS
# where the server offers it, and falls back to plaintext where it does not -- which
# is all a 10.11 client ever did. The flag is accepted by the 10.11 client too.
# Neutron port name: host + full network id (no length limit)
# mgr port owner: auto-deleted by neutron with its subnet
OS_MGR_PORT_OWNER="network:floatingip_agent_gateway"

os_mgr_port_name()
{
    local net_id=$1
    echo -n "$HOSTNAME-$net_id"
}

# OVS/kernel interface name, 15 chars max (IFNAMSIZ): unique per network on this host
os_mgr_iface_name()
{
    local net_id=$1
    echo -n "mgr$(echo $net_id | tr -d '-' | cut -c 1-12)"
}

os_mgr_port_remove()
{
    local net_id=$1
    local proj_id=$2
    local host=$3
    local dbpass=$4
    local pname=$(os_mgr_port_name $net_id)
    local iface=$(os_mgr_iface_name $net_id)
    local suffix=$(echo $net_id | cut -c 1-8)
    local netns="mgr-$suffix"

    local ip_netns_exec="/sbin/ip netns exec $netns"

    $ip_netns_exec ip link set $iface down 2>/dev/null
    /sbin/ip netns del $netns 2>/dev/null
    /usr/bin/ovs-vsctl del-port br-int $iface 2>/dev/null
    local port_id=$(mariadb -B --skip-ssl-verify-server-cert -h $host -u neutron -p$dbpass -D neutron -e "SELECT id FROM ports WHERE name = '$pname'" | tail -n +2)
    if [ -n "$port_id" ] ; then
        $OPENSTACK port delete $port_id
    fi
}

os_mgr_port_clear()
{
    local host=$1
    local dbpass=$2
    local cols="id,ports.network_id,device_id,ip_address,project_id"
    local joined_tables="ports INNER JOIN ipallocations ON ports.id = ipallocations.port_id"
    local stats=$(mariadb -B --skip-ssl-verify-server-cert -h $host -u neutron -p$dbpass -D neutron -e "SELECT $cols FROM $joined_tables WHERE device_owner ='compute:nova'" | tail -n +2)
    for n in $(echo "$stats" | awk '{print $2}' | sort | uniq) ; do
        local proj_ids=$(echo "$stats" | grep $n | awk '{print $5}'| sort | uniq)
        for p in $proj_ids ; do
            os_mgr_port_remove $n $p $host $dbpass
        done
    done
}

# Remove a stale mgr port's OVS interface and netns on this node (by port id).
os_mgr_port_purge()
{
    local net_id=$1
    local port_id=$2

    for i in $(/usr/bin/ovs-vsctl --bare --columns=name find interface external_ids:iface-id=$port_id 2>/dev/null) ; do
        /usr/bin/ovs-vsctl --if-exists del-port br-int $i
    done
    /sbin/ip netns del mgr-$(echo $net_id | cut -c 1-8) 2>/dev/null
}

# Delete mgr-* netns whose network no longer has a mgr port. Args: networks to keep.
os_mgr_netns_sweep()
{
    local keep=" $* "
    for ns in $(/sbin/ip netns 2>/dev/null | awk '/^mgr-/{print $1}') ; do
        case "$keep" in
            *" ${ns#mgr-}"*) ;;
            *) /sbin/ip netns del $ns 2>/dev/null ;;
        esac
    done
}

# Delete mgr* OVS interfaces whose neutron port is gone. Args: port ids to keep.
os_mgr_iface_sweep()
{
    local keep=" $* "
    local i id
    for i in $(/usr/bin/ovs-vsctl list-ports br-int 2>/dev/null | grep '^mgr') ; do
        id=$(/usr/bin/ovs-vsctl --if-exists get interface $i external_ids:iface-id 2>/dev/null | tr -d '"')
        case "$keep" in
            *" $id "*) ;;
            *) /usr/bin/ovs-vsctl --if-exists del-port br-int $i ;;
        esac
    done
}

os_mgr_port_create()
{
    local net_id=$1
    local proj_id=$2
    local cidr=$3
    local host=$4
    local dbpass=$5
    local pname=$(os_mgr_port_name $net_id)
    local iface=$(os_mgr_iface_name $net_id)
    local suffix=$(echo $net_id | cut -c 1-8)
    local netns="mgr-$suffix"

    local port_id=$(mariadb -B --skip-ssl-verify-server-cert -h $host -u neutron -p$dbpass -D neutron -e "SELECT id FROM ports WHERE name = '$pname'" | tail -1)
    local status=$(mariadb -B --skip-ssl-verify-server-cert -h $host -u neutron -p$dbpass -D neutron -e "SELECT status FROM ports WHERE name = '$pname'" | tail -1)
    if [ -n "$port_id" -a "$status" != "ACTIVE" ] ; then
        $OPENSTACK port delete $port_id
        /usr/bin/ovs-vsctl del-port br-int $iface 2>/dev/null
    fi

    port_id=$(mariadb -B --skip-ssl-verify-server-cert -h $host -u neutron -p$dbpass -D neutron -e "SELECT id FROM ports WHERE name = '$pname'" | tail -1)
    if [ -z "$port_id" ] ; then
        port_id=$($OPENSTACK port create --project $proj_id --device-owner $OS_MGR_PORT_OWNER --host=$(hostname) -c id -f value --network $net_id $pname 2>/dev/null)
        /usr/bin/ovs-vsctl del-port br-int $iface 2>/dev/null
    fi

    if [ -z "$port_id" ] ; then
        return 0
    fi

    local cols="mac_address,ip_address"
    local joined_tables="ports INNER JOIN ipallocations ON ports.id = ipallocations.port_id"
    local stats=$(mariadb -B --skip-ssl-verify-server-cert -h $host -u neutron -p$dbpass -D neutron -e "SELECT $cols FROM $joined_tables WHERE id ='$port_id'" | tail -1)
    local pmac=$(echo $stats | awk '{print $1}')
    local pip=$(echo $stats | awk '{print $2}')

    if ! /usr/bin/ovs-vsctl port-to-br $iface >/dev/null 2>&1 ; then
        /usr/bin/ovs-vsctl -- --may-exist add-port br-int $iface \
                           -- set Interface $iface type=internal \
                           -- set Interface $iface external-ids:iface-status=active \
                           -- set Interface $iface external-ids:attached-mac=$pmac \
                           -- set Interface $iface external-ids:iface-id=$port_id \
                           -- set Interface $iface external-ids:skip_cleanup=true 2>/dev/null
    fi
    if ! /sbin/ip netns list | grep -q "^$netns " ; then
        /sbin/ip netns add $netns 2>/dev/null
    fi

    local ip_netns_exec="/sbin/ip netns exec $netns"

    if ! $ip_netns_exec ip link list | grep -q $iface ; then
        ip link set $iface netns $netns 2>/dev/null
    fi
    if ! $ip_netns_exec ip link show $iface | grep -q $pmac ; then
        $ip_netns_exec ip link set $iface address $pmac 2>/dev/null
    fi
    if $ip_netns_exec ip link show $iface | grep -q DOWN ; then
        $ip_netns_exec ip link set $iface up 2>/dev/null
    fi
    if ! $ip_netns_exec ip addr show $iface | grep -q $pip ; then
        $ip_netns_exec ip addr add $pip dev $iface 2>/dev/null
    fi
    if ! $ip_netns_exec route -n | grep -q $iface ; then
        $ip_netns_exec ip route del $cidr dev $iface 2>/dev/null
        $ip_netns_exec ip route add $cidr dev $iface 2>/dev/null
    fi
}

# Echo a reachable compute host if this node is the active controller (HA) or a
# non-HA control node; fail otherwise.
_os_mgr_ping_host()
{
    is_control_node || return 1
    local active_host=$(pcs status 2>/dev/null | awk '/IPaddr2/{print $5}')
    [ -z "$active_host" -o "$active_host" = "$(hostname)" ] || return 1

    local cmp r=
    for cmp in $(cubectl node -r compute list -j | jq -r .[].hostname) ; do
        r=$(echo $cmp | tr -d '\n')
        ping -c 1 -w 1 $r >/dev/null 2>&1 && break
    done
    echo $r
}

# Remove mgr ports on networks without VMs, and their host leftovers. Run every minute.
os_mgr_port_reap()
{
    local r=$1
    [ -n "$r" ] || r=$(_os_mgr_ping_host) || return 0
    [ -n "$r" ] || return 0
    local vm_nets=$(mariadb -B -N -u root -D neutron -e "SELECT DISTINCT network_id FROM ports WHERE device_owner='compute:nova'")
    local mgr="(p.device_owner='cube:mgr' OR (p.device_owner='$OS_MGR_PORT_OWNER' AND p.name LIKE CONCAT('%-', p.network_id)))"
    mariadb -B -N -u root -D neutron -e "SELECT p.id,p.network_id,IFNULL(b.host,''),p.device_owner FROM ports p LEFT JOIN ml2_port_bindings b ON p.id=b.port_id WHERE $mgr" | while read pid n h owner ; do
        # keep ports of networks with VMs; legacy cube:mgr ports are recreated
        echo "$vm_nets" | grep -qx "$n" && [ "$owner" = "$OS_MGR_PORT_OWNER" ] && continue
        ssh -n ${h:-$r} $HEX_SDK os_mgr_port_purge $n $pid 2>/dev/null
        $OPENSTACK port delete $pid 2>/dev/null
    done
    ssh $r $HEX_SDK os_mgr_netns_sweep $(mariadb -B -N -u root -D neutron -e "SELECT DISTINCT p.network_id FROM ports p WHERE $mgr") 2>/dev/null
    ssh $r $HEX_SDK os_mgr_iface_sweep $(mariadb -B -N -u root -D neutron -e "SELECT p.id FROM ports p WHERE $mgr") 2>/dev/null
}

os_nova_instance_ping()
{
    local r
    r=$(_os_mgr_ping_host) || return 0
    local active_host=$(hostname)

    # mysql cols
    #   1: port
    #   2 network_id
    #   3 device_id (instance id)
    #   4 ip_address
    local proto=${1:-arping}
    local dbpass=$(cat /etc/neutron/neutron.conf | grep connection | awk -F':|@' '{print $3}')
    local cols="id,ports.network_id,device_id,ip_address,project_id"
    local joined_tables="ports INNER JOIN ipallocations ON ports.id = ipallocations.port_id"
    local stats=$(mariadb -B -u root -D neutron -e "SELECT $cols FROM $joined_tables WHERE device_owner ='compute:nova'" | tail -n +2)

    os_mgr_port_reap $r

    for n in $(echo "$stats" | awk '{print $2}' | sort | uniq) ; do
        local n_name=$(mariadb -B -u root -D neutron -e "SELECT name FROM networks WHERE id ='$n'" | tail -n +2)
        local netns_exec=
        if [ "$n_name" != "manila_service_network" ] ; then
            local netns_exec="/sbin/ip netns exec mgr-$(echo $n | cut -c 1-8)"
            local proj_ids=$(echo "$stats" | grep $n | awk '{print $5}'| sort | uniq)
            local cidrs=$(mariadb -B -u root -D neutron -e "SELECT cidr FROM subnets WHERE network_id ='$n'" | tail -n +2)
            for p in $proj_ids ; do
                for c in $cidrs ; do
                    # echo $n $p $c $active_host $dbpass
                    ssh $r $HEX_SDK os_mgr_port_create $n $p $c $active_host $dbpass 2>/dev/null
                done
            done
        fi

        for ip in $(echo "$stats" | grep $n | awk '{print $4}') ; do
            local dev_id=$(echo "$stats" | grep "$n.*$ip\s" | awk '{print $3}')
            local resp_time=
            if [ "$proto" == "icmp" ] ; then
                resp_time=$(ssh $r $netns_exec ping -c 1 -w 1 $ip 2>/dev/null | tail -1 | awk '{print $4}' | cut -d '/' -f 2)
            else
                resp_time=$(ssh $r $netns_exec arping -c 1 -w 1 $ip 2>/dev/null | grep -i "reply from" | awk '{print $6}' | sed 's/[^0-9.]*//g')
            fi
            if [ -z "$resp_time" ] ; then
                resp_time=-1
            fi
            if [ "$FORMAT" == "line" ] ; then
                echo "vm.health,host=$HOSTNAME,proto=arping,id=$dev_id,ip=$ip resp=$resp_time"
            fi
        done
    done
}

os_purge_project()
{
    local noconfirm=

    while getopts "y" opt ; do
        case $opt in
            y) noconfirm=1 ;;
            *) exit 1 ;;
        esac
    done
    shift $(($OPTIND - 1))

    local project=$1
    local resources="--resource Backups --resource Snapshots --resource Volumes --resource Zones --resource Images --resource Stacks \
        --resource FloatingIPs --resource RouterInterfaces --resource Routers --resource Ports --resource Networks \
        --resource SecurityGroups --resource Servers --resource LoadBalancers  --resource Objects --resource Containers"
    # --resource Receivers --resource Policies --resource Clusters --resource Profiles

    $OPENSTACK project show "$project" || exit 1

    if [ -z "$noconfirm" ] ; then
        ospurge --dry-run --verbose --purge-project=$project $resources
        read -p "These resouces from project '$project' are going to be deleted. Enter 'Y' to confirm: " ans
        case $ans in
            Y) ;;
            *) echo "Canceled" ; exit 1 ;;
        esac
    fi

    ospurge --verbose --purge-project=$project $resources

    local errors=0

    for server_id in $($OPENSTACK server list --project $project -f json | jq -r .[].ID) ; do
        $OPENSTACK -v server delete $server_id || ((errors++))
    done

    for image_id in $($OPENSTACK image list --project $project -f json | jq -r .[].ID) ; do
        $OPENSTACK -v image delete $image_id || ((errors++))
    done

    for router_id in $($OPENSTACK router list --project $project -f json | jq -r .[].ID) ; do
        for port_id in $($OPENSTACK router show $router_id -f json | jq -r .interfaces_info[].port_id) ; do
            $OPENSTACK -v router remove port $router_id $port_id || ((errors++))
        done

        $OPENSTACK -v router delete $router_id || ((errors++))
    done

    for network_id in $($OPENSTACK network list --project $project -f json | jq -r .[].ID) ; do
        for port_id in $($OPENSTACK port list --network $network_id -f json | jq -r '.[].ID') ; do
            $OPENSTACK -v port delete $port_id || ((errors++))
        done

        $OPENSTACK -v network delete $network_id || ((errors++))
    done

    # Default security group may auto re-generate if project exists
    for sg_id in $($OPENSTACK security group list --project $project -f json | jq -r .[].ID) ; do
        $OPENSTACK -v security group delete $sg_id || ((errors++))
    done

    if (( $errors > 0 )) ; then
        echo "$errors resources are not cleaned. project '$project' is not deleted."
        exit 1
    fi

    # ospurge and the loops above have emptied the project, so only the project itself
    # is left. Not `project purge`: python-openstackclient has no such command any more
    # (neither caracal's 6.6.1 nor epoxy's 7.5.1). Not `project cleanup` either: its
    # heat step deletes every stack heat lists, and heat lists every project's stacks
    # to the admin role this runs with.
    $OPENSTACK -v project delete $project
}

# params:
# $1: project_name
# $2: mgmt_network
# $3: pub_network
os_create_project()
{
    export PROJECT_NAME=$1
    export MGMT_NETWORK=${2:-public}
    export PUB_NETWORK=${3:-public}
    export PROJECT_PASSWORD=$(echo -n $PROJECT_NAME | openssl dgst -sha1 -hmac cube2022 | awk '{print $2}')
    export RANCHER_TOKEN=$($TERRAFORM_CUBE state pull | jq -r '.resources[] | select(.type == "rancher2_bootstrap").instances[0].attributes.token')
    local appfw_pth=/opt/appfw

    ANSIBLE_COLLECTIONS_PATH=/opt/ansible/collections /opt/ansible/bin/ansible-playbook $appfw_pth/ansible/openstack.yaml -e project=$PROJECT_NAME -e password=$PROJECT_PASSWORD -e mgmt_net=$MGMT_NETWORK -e pub_net=$PUB_NETWORK
}

os_light_osc()
{
    if [ "x$1" = "xon" ] ; then
        sed 's/export //' /etc/admin-openrc.sh > /tmp/os.rc
        docker rm -f osc >/dev/null 2>&1 || true
        docker run -d -t --name osc --env-file /tmp/os.rc localhost:5080/osc >/dev/null 2>&1
        rm -f /tmp/os.rc
        ln -sf /usr/bin/osc /usr/local/bin/openstack
    elif [ "x$1" = "xoff" ] ; then
        # remove the override rather than relink it. $OPENSTACK is
        # "timeout <n> /usr/bin/openstack", so "/usr/bin/$OPENSTACK" expanded to three
        # words and ln failed with "target '/usr/local/bin/openstack' is not a
        # directory", leaving the container symlink in place. /usr/bin/openstack is the
        # openstack cli in the antelope venv and /usr/local/bin only ever held this
        # override, so unlinking it is what restores the real client.
        rm -f /usr/local/bin/openstack
        docker rm -f osc >/dev/null 2>&1 || true
    else
        echo "usage: $0 os_light_osc on|off"
    fi
}

os_calibrate_nova_resources()
{
    local ids=$($OPENSTACK server list --all-project --host $HOSTNAME -f value -c ID)

    # calibrate nova/instances folder states from previous power loss
    for id_dir in $(ls -1 /var/lib/nova/instances/ | grep ".*[-].*[-].*[-].*") ; do
        echo ${ids:-EMPTY} | grep -q $id_dir || rm -rf /var/lib/nova/instances/$id_dir
    done
}

# Echo the first OTHER control node whose galera reports a live Primary; rc 0
# when one exists. Bootstrapping over one aborts a node FATAL with
# "conflicting prims". _health_mysql repair has always had this check.
os_galera_live_primary()
{
    local me=$(hostname) node st
    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        [ "x$node" = "x$me" ] && continue
        # subshell: remote_run exits on an unsshable node
        st=$( (remote_run $node "mariadb -u root -N -e \"show status like 'wsrep_cluster_status'\" 2>/dev/null | awk '{print \$2}'") )
        if [ "x$st" = "xPrimary" ] ; then
            echo "$node"
            return 0
        fi
    done
    return 1
}

# Print a peer control whose rabbitmq-server is active; rc 1 if none.
os_rabbitmq_peer_running()
{
    local me=$(hostname) node
    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        [ "x$node" = "x$me" ] && continue
        # subshell: remote_run exits on an unsshable node
        if ( remote_run $node "systemctl is-active -q rabbitmq-server" ) ; then
            echo "$node"
            return 0
        fi
    done
    return 1
}

# Cold start: wipe rabbit state on each reachable peer whose broker is not
# running, so it joins the master's fresh cluster instead of the old one.
os_rabbitmq_cold_reset_peers()
{
    local me=$(hostname) node
    for node in "${CUBE_NODE_CONTROL_HOSTNAMES[@]}" ; do
        [ "x$node" = "x$me" ] && continue
        is_sshable $node || continue
        ssh root@$node "systemctl is-active -q rabbitmq-server || { rm -rf /var/lib/rabbitmq/mnesia/* ; rm -f /etc/appliance/state/rabbitmq_cluster_done ; }" </dev/null
    done
    return 0
}

# Hosts flagged on_maintenance in ANY segment -- instance-HA is OFF for these.
# Reads the field by name: `segment host list -c name -c on_maintenance` does not
# set column order and transposes on_maintenance with reserved.
os_masakari_maintenance_hosts()
{
    local u h
    for u in $($OPENSTACK segment list -f value -c uuid 2>/dev/null) ; do
        for h in $($OPENSTACK segment host list $u -f value -c name 2>/dev/null) ; do
            $OPENSTACK segment host show $u $h 2>/dev/null \
                | awk '$2 == "on_maintenance" && $4 == "True" { f = 1 } END { exit !f }' && echo "$h"
        done
    done
}

# Stop/start the masakari monitors cluster-wide. `cluster poweroff` stops them so
# an orderly shutdown raises no host-failure notification at all, leaving nothing
# to un-set on the way back up -- unlike flagging hosts on_maintenance, which
# shares a field with operator intent and silently disabled instance-HA.
os_masakari_monitors()   # $1 = start|stop
{
    local act=${1:-start} node
    for node in "${CUBE_NODE_COMPUTE_HOSTNAMES[@]}" ; do
        log_info "masakari monitors: $act on $node"
        Quiet -n remote_run $node "systemctl $act masakari-hostmonitor masakari-processmonitor masakari-instancemonitor"
    done
}

# Re-enable this node's compute after a planned stop, once the API answers.
os_resume_hypervisor()
{
    local host=$(hostname) i

    for i in $(seq 1 30) ; do
        $OPENSTACK compute service list --service nova-compute >/dev/null 2>&1 && break
        sleep 10
    done

    # no-op when already enabled. Deliberately NOT unconditional: masakari disables
    # the compute of a host it evacuated, but so does an operator draining a node,
    # and nova records no reason for either (masakari calls services.disable() with
    # none) -- so a disabled compute we did not disable is reported by the masakari
    # health check rather than silently re-enabled here.
    Quiet -n $OPENSTACK compute service set --enable $host nova-compute

    # Let users decide if they want to hard-reboot instances
    # echo YES | hex_cli -c iaas compute reset All
}


# put ONE segment host into masakari maintenance so a PLANNED reboot is not
# cold-evacuated as a host failure
os_segment_host_maintenance()   # $1=host  $2=True|False (default True)
{
    local host=$1 flag=${2:-True}
    for u in $($OPENSTACK segment list -f value -c uuid) ; do
        $OPENSTACK segment host list $u -f value -c name 2>/dev/null | grep -qx "$host" && \
            $OPENSTACK segment host update $u $host --on_maintenance $flag
    done
}

# Take host $1 out of every masakari failover segment that lists it (cluster remove_node).
os_segment_host_remove()
{
    local host=$1 segments u hosts
    segments=$($OPENSTACK segment list -f value -c uuid) || return 1
    for u in $segments ; do
        hosts=$($OPENSTACK segment host list $u -f value -c name) || return 1
        echo "$hosts" | grep -qx "$host" || continue
        $OPENSTACK segment host delete $u $host || return 1
        echo "removed $host from masakari segment $u"
    done
}

# 0 (uniform) only if every control node reports the same MariaDB major.minor
# -- the precondition for mariadb-upgrade; a control-tier signal, not firmware
os_mariadb_version_uniform()
{
    # fail-safe: every control node must be reachable AND matching;
    # unreachable = unknown, any miss => not uniform
    local hosts h v vers=
    hosts=$(cubectl node list -r control -j 2>/dev/null | jq -r '.[].hostname')
    [ -n "$hosts" ] || return 1
    for h in $hosts ; do
        v=$(remote_run "$h" "mariadb -N -e 'SELECT VERSION()' 2>/dev/null" | cut -d- -f1 | cut -d. -f1,2)
        [ -n "$v" ] || return 1
        vers="$vers $v"
    done
    [ "$(printf '%s\n' $vers | sort -u | wc -l)" = "1" ]
}

# 0 (uniform) only if every control node reports the same RabbitMQ minor -- the
# safe precondition to enable feature flags (enabling is IRREVERSIBLE and strands
# nodes that don't support a newly-enabled flag).
os_rabbitmq_version_uniform()
{
    # fail-safe: every control node must be reachable AND matching;
    # unreachable = unknown, any miss => not uniform.
    # Ask a silent node three times, 5 s apart, before calling it a miss: the commit
    # that asks runs during the last control node's upgrade boot, when every control
    # is busy and is_sshable gives a new ssh connection 2 s. One slow answer there
    # left a whole roll's feature flags off (#2164).
    local hosts h i v vers= seen=
    hosts=$(cubectl node list -r control -j 2>/dev/null | jq -r '.[].hostname')
    [ -n "$hosts" ] || return 1
    for h in $hosts ; do
        for i in 1 2 3 ; do
            v=$(remote_run "$h" "rabbitmqctl version 2>/dev/null" | cut -d. -f1,2)
            [ -n "$v" ] && break
            [ $i -eq 3 ] || sleep 5
        done
        if [ -z "$v" ] ; then
            log_info "rabbitmq version: $h did not answer, so not uniform"
            return 1
        fi
        vers="$vers $v"
        seen="$seen $h=$v"
    done
    [ "$(printf '%s\n' $vers | sort -u | wc -l)" = "1" ] && return 0
    log_info "rabbitmq version: not uniform:$seen"
    return 1
}

# Print, on one line, the feature flags the local broker reports disabled, leaving out
# experimental ones (enable_feature_flag all leaves those alone). The next RabbitMQ minor
# makes most of them required and will not start while one is off (#2164). Fails when
# the broker does not answer, so an empty line never stands for "could not tell".
# A flag some cluster node does not know reads "unavailable", so mid-roll ones are not listed.
# rabbitmqctl's own status decides: jq 1.6, the image's, exits 0 on empty input.
os_rabbitmq_flags_disabled()
{
    local out
    out=$(env LANG=en_US.utf8 HOSTNAME=${1:-$HOSTNAME} rabbitmqctl -q list_feature_flags name state stability --formatter json 2>/dev/null) || return 1
    jq -er '[.[] | select(.state == "disabled" and .stability != "experimental") | .name] | join(" ")' <<< "$out"
}

# Derive the Cyborg device profile name for a GPU model string.
#
# Accepts either of the two model strings the product has, because the callers
# see different ones and neither can get the other's cheaply:
#
#   Cyborg's `model`  "NVIDIA Corporation GB202GL [RTX PRO 6000 Blackwell Server Edition]"
#   hex's own `name`  "NVIDIA RTX PRO 6000 Blackwell Server Edition"
#
# Both normalise to the same slug ("rtx_pro_6000_blackwell_server_edition"), which
# is what keeps a profile created through the CLI and one looked up from a card's
# own record naming the same object. A card that is bound to vfio-pci is invisible
# to nvidia-smi and takes up to a cyborg agent period (60s) to appear in the
# accelerator inventory, so the lookup path deliberately uses hex's string.
os_device_profile_name_for()
{
    local model=$1
    local units=${2:-1}
    local name

    # Cyborg carries the marketing name in brackets; hex's string does not and
    # only needs the vendor prefix dropped.
    if echo $model | grep -q '\[' ; then
        name=$(echo $model | awk -F'[' '{print $2}' | awk -F']' '{print $1}')
    else
        name=$(echo $model | sed 's/^NVIDIA //')
    fi

    name=$(echo $name | tr '[:upper:]' '[:lower:]' | tr ' ' '_')
    [ -n "$name" ] || return 1

    echo "${name}_${units}"
}

os_device_profile_create()
{
    local units=${1:-1}

    OLDIFS="$IFS"
    IFS=$'\n'
    for d in $(timeout $SRVTO openstack accelerator device list -f value -c vendor -c std_board_info | sort | uniq) ; do
        if echo $d | grep -q "^10de " ; then
            pid=$(echo $d | awk '{ s = "" ; for (i = 2 ; i <= NF ; i++) s = s $i " " ; print s }' | jq -r .product_id | tr '[:lower:]' '[:upper:]')
            uuid=$(timeout $SRVTO openstack accelerator device list -f value -c uuid -c vendor -c std_board_info | grep $d | head -1 | awk '{print $1}')
            model=$(timeout $SRVTO openstack accelerator device show -f json $uuid | jq -r .model)
            profile_name=$(os_device_profile_name_for "$model" "$units") || continue
            if timeout $SRVTO openstack accelerator device profile list -f value -c name | grep -qx "$profile_name" ; then
                os_device_profile_current "$profile_name" "$pid" "$units"
                [ $? -eq 1 ] || continue
                echo "Replacing device profile $profile_name: it requires traits cyborg no longer reports"
                os_device_profile_remove "$profile_name" || continue
            fi
            echo "Creating device profile for $model (resource unit: $units)"
            profile=$(os_device_profile_groups_for "$pid" "$units") || continue

            timeout $SRVTO openstack accelerator device profile create $profile_name "$profile"
        fi
    done
    IFS="$OLDIFS"
}

# The `groups` document of a pgpu device profile: <units> identical groups,
# each asking for one PGPU carrying this card's trait.
#
# Single source of the trait name on purpose. cyborg's nvidia driver reports a
# pgpu as one CUSTOM_NVIDIA_<PID> since Antelope (drivers/gpu/nvidia/sysinfo.py
# _get_traits); Yoga's CUSTOM_GPU_NVIDIA + CUSTOM_GPU_PRODUCT_ID_<PID> pair is
# gone, and a profile still asking for it never schedules (#1478).
os_device_profile_groups_for()
{
    local pid=$(echo "$1" | tr '[:lower:]' '[:upper:]')
    local units=${2:-1}
    local groups="[" i

    [ -n "$pid" ] || return 1

    for i in $(seq $units) ; do
        [ "$i" -gt "1" ] && groups="${groups},"
        groups="${groups}{\"resources:PGPU\": 1, \"trait:CUSTOM_NVIDIA_$pid\": \"required\"}"
    done

    echo "${groups}]"
}

# Whether the existing device profile $1 asks for what os_device_profile_groups_for
# builds for product id $2 and $3 units: the same keys, group for group.
#
# A profile is reused by name, so one created against an older cyborg keeps
# asking for traits nothing reports any more (#1478) unless someone checks.
# Returns 0 if current, 1 if stale, 2 if Cyborg cannot be asked or has no
# profile of that name -- a caller must not replace a profile on a 2.
os_device_profile_current()
{
    local name=$1 pid=$2 units=${3:-1}
    local out rc have want

    out=$($OPENSTACK accelerator device profile list -f json 2>&1)
    rc=$?
    if [ $rc -ne 0 ] ; then
        log_error "os_device_profile_current: openstack accelerator device profile list exited $rc: ${out//$'\n'/ }"
        return 2
    fi

    have=$(printf '%s' "$out" | jq -c --arg n "$name" '[.[] | select(.name == $n) | .groups[] | keys]' 2>/dev/null)
    if [ -z "$have" ] || [ "$have" = "[]" ] ; then
        log_error "os_device_profile_current: no device profile named $name"
        return 2
    fi

    want=$(os_device_profile_groups_for "$pid" "$units" | jq -c '[.[] | keys]') || return 2
    [ "$have" = "$want" ]
}

# Delete the device profile named $1.
#
# By uuid, the only form `openstack accelerator device profile delete` takes.
# Cyborg refuses while an ARQ still references the profile (foreign key on
# extended_accelerator_requests), so a profile in use by an instance survives.
os_device_profile_remove()
{
    local name=$1 uuid out rc

    out=$($OPENSTACK accelerator device profile list -f json 2>&1)
    rc=$?
    if [ $rc -ne 0 ] ; then
        log_error "os_device_profile_remove: openstack accelerator device profile list exited $rc: ${out//$'\n'/ }"
        return $rc
    fi

    uuid=$(printf '%s' "$out" | jq -r --arg n "$name" '.[] | select(.name == $n) | .uuid' 2>/dev/null)
    if [ -z "$uuid" ] ; then
        log_error "os_device_profile_remove: no device profile named $name"
        return 1
    fi

    out=$($OPENSTACK accelerator device profile delete "$uuid" 2>&1)
    rc=$?
    if [ $rc -ne 0 ] ; then
        log_error "os_device_profile_remove: deleting device profile $name ($uuid) exited $rc: ${out//$'\n'/ }"
        return $rc
    fi
}

# Create one device profile from values the caller already has.
#
# Exists so a profile can be created without asking Cyborg anything: a card
# just carved to pgpu does not appear in the accelerator inventory until the
# agent's next period (periodic_interval, default 60s), so the carve path
# cannot look its own card up there. Both values are available locally -- the
# model name from hex's config.json, the product id from sysfs.
os_device_profile_create_with()
{
    local name=$1 pid=$2 units=${3:-1}

    if [ -z "$name" ] || [ -z "$pid" ] ; then
        log_error "os_device_profile_create_with: name and product id are required"
        return 1
    fi

    local groups
    groups=$(os_device_profile_groups_for "$pid" "$units") || return 1

    local out rc
    out=$($OPENSTACK accelerator device profile create "$name" "$groups" 2>&1)
    rc=$?
    if [ $rc -ne 0 ] ; then
        log_error "os_device_profile_create_with: creating device profile $name exited $rc: ${out//$'\n'/ }"
        return $rc
    fi

    echo "$name"
}

# Names of every Cyborg device profile that currently exists, one per line.
#
# Fails loudly rather than reporting "none": an empty answer and an unreachable
# Cyborg are indistinguishable to the caller otherwise, and the caller uses this
# to decide whether a profile still needs creating (#1247 is the same mistake in
# gpu_vgpu_profile_list).
os_device_profile_names()
{
    local out rc
    out=$($OPENSTACK accelerator device profile list -f value -c name 2>&1)
    rc=$?
    if [ $rc -ne 0 ] ; then
        log_error "os_device_profile_names: openstack accelerator device profile list exited $rc: ${out//$'\n'/ }"
        return $rc
    fi

    printf '%s\n' "$out"
}

os_device_profile_delete()
{
    $OPENSTACK accelerator device profile delete $1 2>/dev/null
}

os_nova_gpu_server_list()
{
    for fid in $($OPENSTACK flavor list --long --all -f value -c ID -c Properties | grep "accel:device_profile" | awk '{print $1}') ; do
        local list=$($OPENSTACK server list --all-project -f value -c Name -c ID -c Flavor -c Host --flavor $fid)
        if [ -n "$list" ] ; then
            if [ "$VERBOSE" == "1" ] ; then
                echo "$list" | awk '{printf "%-60s (ID: %s, Host: %s, Flavor: %s)\n", $2, $1, $4, $3}'
            else
                echo "$list" | awk '{print $1}'
            fi
        fi
    done
}

os_nova_pgpu_host_list_by_instance_id()
{
    local instance_id=$1

    local arqs_state=$($OPENSTACK accelerator arq list -f value -c uuid -c device_profile_name -c instance_uuid | grep $instance_id)
    if [ -z "$arqs_state" ] ; then
        return 0
    fi

    local orig_host=$($OPENSTACK server show $instance_id -c OS-EXT-SRV-ATTR:hypervisor_hostname -f value)
    local arq_state=$(echo "$arqs_state" | head -1)
    local gcount=$(echo "$arqs_state" | wc -l)
    local arq=$(echo $arq_state | awk '{print $1}')
    local device_profile=$(echo $arq_state | awk '{print $2}')

    # The traits the profile requires, e.g. CUSTOM_NVIDIA_2531. Read by key, not
    # by position: how many there are depends on cyborg's release (#1478).
    local traits=$($OPENSTACK accelerator device profile list -f json \
        | jq -r --arg n "$device_profile" '.[] | select(.name == $n) | .groups[0] // {}
            | to_entries[] | select(.value == "required" and (.key | startswith("trait:")))
            | .key | ltrimstr("trait:")' | tr '\n' ' ')
    if [ -z "$traits" ] ; then
        log_error "os_nova_pgpu_host_list_by_instance_id: device profile $device_profile requires no trait"
        return 1
    fi

    declare -A hosts
    declare -A rpids

    # e.g. 27497500-f2d7-3d91-be6f-49b7de5a3075 OWNER_CYBORG,CUSTOM_NVIDIA_2BB5
    for rp in $($OPENSTACK allocation candidate list --resource PGPU=1 -f value -c "resource provider" -c traits \
            | awk -v want="$traits" '{
                delete have ; split($2, t, ",") ; for (i in t) have[t[i]] = 1
                n = split(want, w, " ") ; for (i = 1 ; i <= n ; i++) if (!(w[i] in have)) next
                print $1 }' | sort) ; do
        local host=$(/usr/bin/mariadb -u root -D placement -e "select uuid,name from resource_providers where uuid='$rp'" | grep $rp | awk '{print $2}' | awk -F"_" '{print $1}')
        (( hosts[$host]++ ))
        if [ "${hosts[${host}]}" -le "$gcount" ] ; then
            rpids[$host]="${rpids[${host}]},$rp"
        fi
    done

    for key in ${!hosts[@]} ; do
        if [ "${hosts[${key}]}" -ge "$gcount" -a "$key" != "$orig_host" ] ; then
            if [ "$VERBOSE" == "1" ] ; then
                echo "${key} (${hosts[${key}]} matched GPUs. Picked RPs=${rpids[${key}]#?})"
            else
                echo "${key}_${rpids[${key}]#?}"
            fi
        fi
    done
}

# A value from nova.conf's [service_user], the identity nova sends its service token as.
_os_nova_service_user()
{
    awk -v k="$1" '
        /^\[/ { s = $0; next }
        s == "[service_user]" {
            n = $0; sub(/[ \t]*=.*/, "", n)
            if (n == k) { sub(/^[^=]*=[ \t]*/, ""); print; exit }
        }' /etc/nova/nova.conf
}

# Make one of the ARQ calls cyborg keeps for nova: bind, unbind, or delete a bound ARQ.
#
# cyborg 14.1.0 (CVE-2026-40214) refuses those three with 403 unless the request also
# carries a service token whose user holds the service role -- how it stops a tenant
# from rewriting the ARQs nova manages. nova does no ARQ bookkeeping for a cold
# migration, so os_instance_pgpu_migrate does it itself and has to present the token
# nova would: nova's own [service_user] identity, from nova.conf on this control node.
# The osc cli has no way to attach a service token, hence curl.
#
# $1 = method, $2 = path under the accelerator endpoint, $3 = json body (optional).
# Returns non-zero, and logs the status, unless cyborg answers 2xx.
_os_arq_as_nova()
{
    local url token stoken code

    url=$($OPENSTACK endpoint list --service accelerator --interface internal -f value -c URL | head -1)
    token=$($OPENSTACK token issue -f value -c id)
    stoken=$(OS_USERNAME=$(_os_nova_service_user username) \
             OS_PASSWORD=$(_os_nova_service_user password) \
             OS_PROJECT_NAME=$(_os_nova_service_user project_name) \
             OS_USER_DOMAIN_NAME=$(_os_nova_service_user user_domain_name) \
             OS_PROJECT_DOMAIN_NAME=$(_os_nova_service_user project_domain_name) \
             $OPENSTACK token issue -f value -c id)
    code=$(timeout $SRVTO curl -s -o /dev/null -w '%{http_code}' -X $1 \
               -H "X-Auth-Token: $token" -H "X-Service-Token: $stoken" \
               -H "OpenStack-API-Version: accelerator 2.1" \
               -H "Content-Type: application/json" ${3:+-d "$3"} "$url$2")
    [ "${code:0:1}" = "2" ] && return 0
    log_error "_os_arq_as_nova: $1 $2 returned HTTP $code"
    return 1
}

os_instance_pgpu_migrate()
{
    local instance_id=$1
    local host=$(echo $2 | awk -F"_" '{print $1}')
    local rps=$(echo $2 | awk -F"_" '{print $2}')
    local arqs_state=$($OPENSTACK accelerator arq list -f value -c uuid -c device_profile_name -c instance_uuid | grep $instance_id)
    local device_profile=$(echo "$arqs_state" | head -1 | awk '{print $2}')
    local gnum=$(echo $device_profile | awk -F"_" '{print $NF}')

    echo -n "unbinding accelerator from the original host ... "
    for arq in $(echo "$arqs_state" | awk '{print $1}') ; do
        _os_arq_as_nova PATCH /accelerator_requests \
            "{\"$arq\": [{\"path\": \"/hostname\", \"op\": \"remove\"}, {\"path\": \"/device_rp_uuid\", \"op\": \"remove\"}, {\"path\": \"/instance_uuid\", \"op\": \"remove\"}]}"
        _os_arq_as_nova DELETE "/accelerator_requests?arqs=$arq"
    done
    $OPENSTACK resource provider allocation unset --resource-class PGPU $instance_id >/dev/null 2>&1
    echo "done"

    echo -n "migrating to host $host... "
    $OPENSTACK server migrate --os-compute-api-version 2.56 --host $host --wait $instance_id >/dev/null 2>&1
    $OPENSTACK server migration confirm $instance_id >/dev/null 2>&1
    echo "done"

    echo -n "binding accelerator of $host... "
    local ins_state=$($OPENSTACK server show -f value -c project_id -c user_id $instance_id)
    local project_id=$(echo $ins_state | awk '{print $1}')
    local user_id=$(echo $ins_state | awk '{print $2}')

    $OPENSTACK accelerator arq create $device_profile >/dev/null 2>&1
    local arqs=$($OPENSTACK accelerator arq list -f value -c state -c device_profile_name -c uuid | grep "Initial.*$device_profile" | awk '{print $1}')
    local arq_arr=($arqs)
    local alloc_str=
    local idx=0
    for rp in $(echo $rps | tr ',' ' ') ; do
        # project_id makes the ARQ the instance owner's: cyborg 14.1.0 shows a
        # non-admin caller -- nova acting for that owner included -- only the ARQs of
        # its own project, and would otherwise stamp the caller's, admin's, on it.
        _os_arq_as_nova PATCH /accelerator_requests \
            "{\"${arq_arr[${idx}]}\": [{\"path\": \"/hostname\", \"op\": \"add\", \"value\": \"$host\"}, {\"path\": \"/device_rp_uuid\", \"op\": \"add\", \"value\": \"$rp\"}, {\"path\": \"/instance_uuid\", \"op\": \"add\", \"value\": \"$instance_id\"}, {\"path\": \"/project_id\", \"op\": \"add\", \"value\": \"$project_id\"}]}"
        alloc_str="$alloc_str --allocation rp=$rp,PGPU=1"
        idx=$(( idx + 1 ))
    done
    $OPENSTACK resource provider allocation set --project-id $project_id --user-id $user_id $alloc_str $instance_id >/dev/null 2>&1
    echo "done"

    echo -n "hard rebooting the instance ... "
    $OPENSTACK server reboot --hard --wait $instance_id >/dev/null 2>&1
    echo "done"

    $OPENSTACK server show -c id -c hostname -c hypervisor_hostname -c addresses $instance_id
}

os_nova_list()
{
    for i in "$@" ; do
        case $i in
            id|ID|Id)
                fields+='$2 ' ;;
            name|NAME|Name)
                fields+='$3 ' ;;
            tenantid|TENANTID|TenantID|TenantId)
                fields+='$4 ' ;;
            status|STATUS|Status)
                fields+='$5 ' ;;
            taskstate|TASKSTATE|TaskState)
                fields+='$6 ' ;;
            powerstate|POWERSTATE|PowerState)
                fields+='$7 ' ;;
            networks|NETWORKS|Networks)
                fields+='$8 ' ;;
            *) ;;
        esac
    done
    if [ "x$fields" = "x" ] ; then
        $NOVA list --all-tenants
    else
        eval "$NOVA list --all-tenants | awk -F'|' '/\|/ && !/ID/ { print ${fields} }' | tr -s ' ' | sed -e \"s/^ //\" -e \"s/ $//\""
    fi
}

os_cinder_volume_metadata()
{
    local volume_id=${1:-NOSUCHID}
    local metadata_key=$2
    local metadata_val=$3

    if [ "x$metadata_key" = "x" -o "x$metadata_val" = "x" ] ; then
        if [ "$VERBOSE" == "1" ] ; then
            $OPENSTACK volume show $volume_id -f json | jq -r ".volume_image_metadata" 2>/dev/null | sed -e 's/"//g' -e 's/,//g' | grep "^  [a-zA-Z]" | sort
        else
            $OPENSTACK volume show $volume_id -f json | jq -r ".volume_image_metadata | keys" 2>/dev/null | jq -r .[] 2>/dev/null | sort
        fi
    else
        cinder image-metadata $volume_id set ${metadata_key}=${metadata_val}
    fi
}

os_cinder_volume_list()
{
    local vol_json=$($OPENSTACK volume list --all-project -f json)
    for id in $(echo $vol_json | jq -r .[].ID) ; do
        name=$(echo $vol_json | jq -r ".[] | select(.ID == \"$id\").Name")
        echo ${name:-NA} | grep -v -q -e "pvc[-]" -e "NA" || continue
        if [ "$VERBOSE" == "1" ] ; then
            status=$(echo $vol_json | jq -r ".[] | select(.ID == \"$id\").Status")
            printf "%s %12s %s\n" "$id" "(${status:-NA})" "${name:-NA}"
        else
            printf "%s\n" "$id"
        fi
    done
}

os_glance_image_list()
{
    local img_json=$($OPENSTACK image list -f json)
    for id in $(echo $img_json | jq -r .[].ID) ; do
        if [ "$VERBOSE" == "1" ] ; then
            name=$(echo $img_json | jq -r ".[] | select(.ID == \"$id\").Name")
            status=$(echo $img_json | jq -r ".[] | select(.ID == \"$id\").Status")
            printf "%s %12s %s\n" "$id" "(${status:-NA})" "${name:-NA}"
        else
            printf "%s\n" "$id"
        fi
    done
}

os_glance_image_metadata()
{
    local image_id=${1:-NOSUCHID}
    local metadata_key=$2
    local metadata_val=$3

    if [ "x$metadata_key" = "x" -o "x$metadata_val" = "x" ] ; then
        if [ "$VERBOSE" == "1" ] ; then
            $OPENSTACK image show $image_id -f json | jq -r ".properties" 2>/dev/null | sed -e 's/"//g' -e 's/,//g' | grep "^  [a-zA-Z]" | sort
        else
            $OPENSTACK image show $image_id -f json | jq -r ".properties | keys" 2>/dev/null | jq -r .[] 2>/dev/null | sort
        fi
    else
        glance image-update $image_id --property ${metadata_key}=${metadata_val}
    fi
}

os_volume_image_list()
{
    os_cinder_volume_list
    os_glance_image_list
}

os_volume_image_metadata()
{
    local image_id=${1:-NOSUCHID}
    local metadata_key=$2
    local metadata_val=$3

    if $OPENSTACK image list -f value -c ID | grep -q $image_id ; then
        os_glance_image_metadata $image_id $metadata_key $metadata_val
    elif $OPENSTACK volume list -f value -c ID --all-projects | grep -q $image_id ; then
        os_cinder_volume_metadata $image_id $metadata_key $metadata_val
    else
        Error "$image_id is neither a valid Glance Image ID, nor Cinder Volume ID"
    fi
}
