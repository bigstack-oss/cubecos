# CUBE SDK

# PROG must be set before sourcing this file
if [ -z "$PROG" ] ; then
    echo "Error: PROG not set" >&2
    exit 1
fi

stats_safe_echo()
{
    local key=$1
    local value=$2
    local def=$3

    if [ -n "$value" -a "$value" != "null" ] ; then
        echo "$key=$value"
    else
        echo "$key=$def"
    fi
}

# Prunes per-VM series whose instance has stopped reporting. The per-VM measurements moved
# from the monasca database to telegraf.def when monasca was removed (issue #672), and
# `hex_sdk instance_metrics_collect` wrote them until #767 removed Kapacitor, their way into
# InfluxDB -- including vm.host_alive_status, which existed precisely so this function has a
# liveness signal to key on rather than having to know which of the per-VM measurements is
# the reliable one. Nothing writes them now, so each series goes once it is older than $1.
#
# `drop series where resource_id = ...` is database-wide: it spans every measurement and
# every retention policy in the database, so moving these series out of a database monasca
# had to itself and into the shared telegraf one widened what that statement can reach. It
# is still safe because every series in telegraf that carries the tag carries an instance
# UUID in it. Measured on jim-1cc, `SHOW SERIES` returns resource_id on the eight vm.*
# measurements instance_metrics_collect writes and on the three storage_usage_collect writes
# per instance (storage_usage, storage_usage_guest and vm.disk.usage_perc, whose resource_id
# is the record's instance_id and is left out of a record that has none), and on nothing
# else -- the host and cluster series key on other tags entirely (node.health on `node`,
# vm.health on `id`, storage_pool_usage on `pool`, the ceph_* and the telegraf input
# measurements on `host`), so none of them is a candidate for deletion at any value of
# $rid. That is the invariant to preserve: resource_id in the telegraf database means an
# instance UUID, so a new writer must not reuse the tag name for another kind of object.
stats_inactive_vm_drop()
{
    local time=$1
    local active=$(influx -host $(shared_id) -format json -database $TELEGRAF_DB -execute "select resource_id,last(value) from \"vm.host_alive_status\" where time >= now() - $time group by resource_id" | jq -r .results[].series[].tags.resource_id 2>/dev/null | tr '\n' ',')

    readarray rid_array <<< "$(influx -host $(shared_id) -format json -database $TELEGRAF_DB -execute "select resource_id,last(value) from \"vm.host_alive_status\" group by resource_id" | jq -r .results[].series[].tags.resource_id 2>/dev/null)"
    declare -p rid_array > /dev/null
    for rid_entry in "${rid_array[@]}" ; do
        local rid=$(echo $rid_entry | tr -d '\n')
        [ ! -n "$rid" ] && continue
        if ! echo ",$active" | grep -q ",$rid," ; then
            echo "drop stats of vm resource $rid"
            influx -host $(shared_id) -format json -database $TELEGRAF_DB -execute "drop series where resource_id = '$rid'" >/dev/null
        fi
    done
}

stats_inactive_router_drop()
{
    local time=$1
    local active=$(influx -host $(shared_id) -format json -database $TELEGRAF_DB -execute "select last(sess_count) from \"vrouter.stats\" where time >= now() - $time group by router" | jq -r .results[].series[].tags.router 2>/dev/null | tr '\n' ',')

    readarray rid_array <<< "$(influx -host $(shared_id) -format json -database $TELEGRAF_DB -execute "select last(sess_count) from \"vrouter.stats\" group by router" | jq -r .results[].series[].tags.router 2>/dev/null)"
    declare -p rid_array > /dev/null
    for rid_entry in "${rid_array[@]}" ; do
        local rid=$(echo $rid_entry | tr -d '\n')
        [ ! -n "$rid" ] && continue
        if ! echo ",$active" | grep -q ",$rid," ; then
            echo "drop stats of router resource $rid"
            influx -host $(shared_id) -format json -database $TELEGRAF_DB -execute "drop series where router = '$rid'" >/dev/null
        fi
    done
}

# Usage: $PROG stats_op_summary
stats_op_summary()
{
    Debug "Get cluster cpu memory storage summary"

    SHELL_TMPFILE=$(mktemp /tmp/shell.XXXXXX)
    openstack hypervisor stats show -f shell --prefix hypervisors_stats_ | gawk '{gsub("\"","") ; print $0}' > $SHELL_TMPFILE
    source $SHELL_TMPFILE
    rm -f $SHELL_TMPFILE
    unset SHELL_TMPFILE
    echo "vcpu_total=$hypervisors_stats_vcpus"
    echo "vcpu_used=$hypervisors_stats_vcpus_used"
    echo "memory_mb_total=$hypervisors_stats_memory_mb"
    echo "memory_mb_used=$hypervisors_stats_memory_mb_used"

    local ceph_df=$($CEPH df -f json)
    local storage_bytes_total=$(echo $ceph_df | jq -c .stats.total_bytes)
    local storage_bytes_used=$(echo $ceph_df | jq -c .stats.total_used_bytes)
    echo "storage_bytes_total=$storage_bytes_total"
    echo "storage_bytes_used=$storage_bytes_used"
}

# Usage: $PROG stats_infra_summary
stats_infra_summary()
{
    Debug "Get infrastructure summary (instance and host)"

    ORIG_IFS=$IFS
    IFS='\n'
    local compute_summary=$(openstack host list -c "Host Name" -c Service -f value | grep -v "\-ironic" | awk '{print $2}')
    local control=$(echo $compute_summary | grep scheduler | wc -l)
    local compute=$(echo $compute_summary | grep compute | wc -l)
    local storage=$(timeout 5 ceph osd status 2>&1 | grep exists | awk '{print $2}' | sort | uniq | wc -l)
    echo "role_total=$(( control + compute + storage ))"
    echo "role_control=$control"
    echo "role_compute=$compute"
    echo "role_storage=$storage"

    local vm_summary=$(openstack server list --all-projects --format value -c Status)
    echo "vm_running=$(echo $vm_summary | grep ACTIVE | wc -l)"
    echo "vm_stopped=$(echo $vm_summary | grep SHUTOFF | wc -l)"
    echo "vm_suspended=$(echo $vm_summary | grep SUSPENDED | wc -l)"
    echo "vm_paused=$(echo $vm_summary | grep PAUSED | wc -l)"
    echo "vm_error=$(echo $vm_summary | grep ERROR | wc -l)"
    echo "vm_total=$(echo $vm_summary | grep \[ACTIVE\|SHUTOFF\|SUSPENDED\|PAUSED\|ERROR\] | wc -l )"
    IFS=$ORIG_IFS
}

stats_ceph_osd_cmd()
{
    local stats=$($CEPH -s -f json 2>/dev/null)

    if [ -n "$stats" ] ; then
        local epoch=$(echo $stats | jq .osdmap.epoch)
        local num_osds=$(echo $stats | jq .osdmap.num_osds)
        local num_up_osds=$(echo $stats | jq .osdmap.num_up_osds)
        local num_in_osds=$(echo $stats | jq .osdmap.num_in_osds)
        local num_remapped_pgs=$(echo $stats | jq .osdmap.num_remapped_pgs)
        echo "ceph_osdmap_cmd,host=$HOSTNAME epoch=$epoch,num_osds=$num_osds,num_up_osds=$num_up_osds,num_in_osds=$num_in_osds,num_remapped_pgs=$num_remapped_pgs"
    fi
}

stats_bootstrap()
{
    local flg="-v"
    if [ "x$FORMAT" = "xjson" ] ; then
        flg+="j"
    fi

    cmd $flg "cat -v /run/cube_bootstrap.log 2>/dev/null | sed 's/ \^M//g' ; egrep -v -q -i 'fail|error' /run/cube_bootstrap.log 2>/dev/null"
}

stats_partition()
{
    local mpt=/mnt/target
    local log=$mpt/var/log/install.log
    local num_node=${#CUBE_NODE_LIST_HOSTNAMES[@]}

    cmd MountOtherPartition

    local num_success=$(cmd -v "grep '^Firmware .* has been updated with success' $log" | cut -d "|" -f2 | grep "^0$" | wc -l)
    if [ $num_success -eq $num_node ] ; then
        [ "x$VERBOSE" != "x1" ] || echo "Firmware update ${num_success}/${num_node} succeeded. Evacuate all VMs, if any, before rebooting master control."
        return 0
    elif [ $num_success -gt 0 -a $num_success -lt $num_node ] ; then
        [ "x$VERBOSE" != "x1" ] || echo "Firmware update failed with only ${num_success}/${num_node} nodes successfully partitioned. On the failed nodes, run CLI update update."
        return 1
    elif ! cmd "mountpoint -- $mpt" ; then
        [ "x$VERBOSE" != "x1" ] || echo "Firmware update failed with target partition corrupted. If some nodes succeeded, run CLI update update on failed nodes. Otherwise, confirm firmware source, verify checksum and disk health."
        return 2
    else
        [ "x$VERBOSE" != "x1" ] || echo "Firmware update failed with unknown errors that need to be investigated"
        return 3
    fi
    cmd "umount $mpt"
}
