# CUBE SDK

# PROG must be set before sourcing this file
if [ -z "$PROG" ] ; then
    echo "Error: PROG not set" >&2
    exit 1
fi

ceph_status()
{
    local type=${1:-na}

    $CEPH -s
    $CEPH osd status

    case $type in
        detail|details)
            printf "\nDETAIL:\n"
            $CEPH health detail
            printf "\nLATENCY:\n"
            $CEPH osd perf
            printf "\nPOOL USAGE:\n"
            $CEPH df
            printf "\nOSD USAGE:\n"
            $CEPH osd df
            printf "\nPOOL STATS:\n"
            $CEPH osd pool autoscale-status
            ;;
    esac
}

ceph_check_usage()
{
    local output="[]"
    local cluster_usage="$(ceph df -f json | jq -r ".stats.total_used_raw_ratio" | awk '{printf "%.0f", $1 * 100}')"
    local cluster_output="$(jq -c -n \
        --arg host "cluster" \
        --arg component "cluster" \
        --arg used "$cluster_usage" \
        '{host: $host, component: $component, used_percent: $used | tonumber}')"
    output="$(echo "$output" | jq -c \
        --argjson cluster "$cluster_output" \
        '. += [$cluster]')"

    local osd_usages="$(ceph osd df -f json | jq -c '.nodes | map({name,utilization})')"
    while read -r osd_usage ; do
        local component="$(echo "$osd_usage" | jq -r ".name")"
        local used="$(echo "$osd_usage" | jq -r ".utilization" | awk '{printf "%.0f", $1}')"
        local host="$(ceph osd find "$component" -f json | jq -r '.host')"

        local osd_output="$(jq -c -n \
            --arg host "$host" \
            --arg component "$component" \
            --arg used "$used" \
            '{host: $host, component: $component, used_percent: $used | tonumber}')"
        output="$(echo "$output" | jq -c \
            --argjson osd "$osd_output" \
            '. += [$osd]')"
    done <<< "$(echo "$osd_usages" | jq -c '.[]')"

    echo -n "$output"
}

ceph_get_host_by_id()
{
    local osd_id=${1#osd.}
    $CEPH osd ls 2>/dev/null | grep -q "${osd_id:-BADOSDID}" || return 1
    local host=$($CEPH osd find $osd_id -f json 2>/dev/null | jq -r .host)

    # make another attempt to find host
    if [ -z "$host" ] ; then
        host=$($CEPH device ls-by-daemon osd.$osd_id --format json 2>/dev/null | jq -r ".[].location[].host")
    fi
    if [ -z "$host" ] ; then
        host=$($CEPH osd tree -f json 2>/dev/null | jq -r --arg OSDID $osd_id ".nodes[] | select(.type == \"host\") | select(.children[] | select(. == ($OSDID | tonumber))).name")
    fi
    if [ -z "$host" ] ; then
        cmd "ceph-volume lvm list --format json 2>/dev/null | jq -r '.[][] | select(.tags.\"ceph.osd_id\" == \"$osd_id\")' | grep -q osd-block && hostname" | cut -d"|" -f3
    fi

    echo -n $host
}

ceph_get_ids_by_dev()
{
    local dev=$1
    # ceph device ls doesn't always show correct osds associated with devices
    # local ids=$($CEPH device ls-by-host $HOSTNAME --format json | jq -r ".[] | select(.location[].dev == \"${dev#/dev/}\").daemons[]" | sed "s/osd.//g" | sort -u)
    # raw-list only this device and its partitions; a full scan hangs on FC/nbd paths
    local ids= p
    if $HEX_SDK storage_is_das "$dev" ; then
        ids=$(for p in "$dev" $(lsblk -pnlo NAME "$dev" 2>/dev/null | tail -n +2) ; do
                  ceph-volume raw list "$p" --format json 2>/dev/null
              done | jq -s -r "add // {} | .[] | .osd_id" | sort -u | while read -r osdid ; do $CEPH osd ls | grep "^${osdid}$" ; done)
    fi
    ids+=$(ceph-volume lvm list --format json | jq -r ".[][] | select(.devices[] == \"$dev\").tags.\"ceph.osd_id\"")

    echo -n $ids
}

ceph_get_dev_by_id()
{
    local osd_id=${1#.osd}
    local dev=$(ceph_volume_raw_list_das | jq -r ".[] | select(.osd_id == $osd_id).device")
    if echo $dev | grep -q '/dev/mapper' ; then
        dev=$(ceph-volume lvm list --format json | jq -r ".[][] | select(.tags.\"ceph.osd_id\" == \"$osd_id\").devices[]")
    fi
    echo -n $dev
}

ceph_get_sn_by_dev()
{
    local dev=$1
    local blkdevs=$(lsblk -J | jq -r .blockdevices[])
    while read blkdev ; do
        parent_dev=$(echo $blkdev | jq -r ". | select(.children[].name == \"${dev#/dev/}\").name" 2>/dev/null)
        if [ "x$parent_dev" != "x" ] ; then
            dev="/dev/$parent_dev"
            break
        fi
    done < <(echo $blkdevs | jq -c)
    local smart_flg="-i"
    local smart_log=$(smartctl $smart_flg $dev)

    if smartctl $smart_flg $dev | grep -q -i 'megaraid,N' ; then
        selected_dev=$(lshw -class disk -disable network -json 2>/dev/null | jq -r ".[] | select(.logicalname == \"${dev}\")")
        selected_dev_id=$(echo $selected_dev | jq -r .id | cut -d":" -f2)
        smart_flg+=" -d megaraid,${selected_dev_id}"
    fi
    local sn=$(smartctl $smart_flg $dev 2>/dev/null | grep -i "Serial number" | cut -d":" -f2 | xargs)
    [ "x$sn" != "x" ] || sn=$($CEPH device ls | grep "${HOSTNAME}:${dev#/dev/}" | awk '{print $1}')
    echo -n $sn
}

ceph_get_cache_by_backpool()
{
    local backpool=${1:-$BUILTIN_BACKPOOL}
    if [ "$backpool" = "$BUILTIN_BACKPOOL" ] ; then
        local cachepool=$BUILTIN_CACHEPOOL
    else
        local cachepool=${backpool%-pool}-cache
    fi

    echo -n $($CEPH osd pool ls | grep "^${cachepool}$")
}

ceph_get_pool_in_cacheable_backpool()
{
    local pool=${1:-NOSUCHPOOL}
    for p in $(ceph_cacheable_backpool_list) ; do
        if [ "$pool" = "$p" ] ; then
            echo $pool
            break
        fi
    done
}

ceph_cacheable_backpool_list()
{
    local cacheable_pools="$($CEPH osd pool ls | egrep -v "^${BUILTIN_CACHEPOOL}$|[.]rgw[.]|^cephfs_metadata$|^[.]mgr$|[-]cache$|^k8s-volumes$|^cephfs_data$|^rbd$|^glance-images$|^volume-backups$|^cinder-volumes-ssd$")"
    if [ "$VERBOSE" == "1" ] ; then
        for backpool in $cacheable_pools ; do
            if [ "$backpool" = "$BUILTIN_BACKPOOL" ] ; then
                cachepool=$BUILTIN_CACHEPOOL
            else
                cachepool=$($CEPH osd pool ls | grep "${backpool%-pool}-cache$")
            fi
            printf "%s%s\n" $backpool ${cachepool:+"/$cachepool"}
        done
    else
        for backpool in $cacheable_pools ; do
            printf "%s\n" $backpool
        done
    fi
}

ceph_backpool_cache_list()
{
    local cachepools="$($CEPH osd pool ls | egrep "$BUILTIN_CACHEPOOL|[-]cache$")"
    local backpool=${1:-$BUILTIN_BACKPOOL}

    for cachepool in $cachepools ; do
        if [ "$cachepool" = "$BUILTIN_CACHEPOOL" ] ; then
            backpool=$BUILTIN_BACKPOOL
        else
            backpool=$($CEPH osd pool ls | grep "${cachepool%-cache}-pool$")
            [ "x$backpool" != "x" ] || backpool=$($CEPH osd pool ls | grep "${cachepool%-cache}$")
        fi
        if [ "$VERBOSE" == "1" ] ; then
            [ "x$(ceph_osd_test_cache $backpool)" = "xoff" ] || printf "%s%s\n" $backpool ${cachepool:+"/$cachepool"}
        else
            [ "x$(ceph_osd_test_cache $backpool)" = "xoff" ] || printf "%s\n" $backpool
        fi
    done
}

ceph_mon_map_create()
{
    local conf=${1:-/etc/ceph/ceph.conf}
    if ! sudo -u ceph $CEPH -c $conf mon getmap -o $MAPFILE >/dev/null 2>&1 ; then
        if systemctl status ceph-mon@$HOSTNAME >/dev/null 2>&1 ; then
            Quiet -n systemctl stop ceph-mon@$HOSTNAME
            Quiet -n sudo -u ceph ceph-mon -i $HOSTNAME --extract-monmap $MAPFILE
            Quiet -n systemctl start ceph-mon@$HOSTNAME
        else
            Quiet -n sudo -u ceph ceph-mon -i $HOSTNAME --extract-monmap $MAPFILE
        fi
    fi
}

ceph_mon_map_inject()
{
    sudo -u ceph ceph-mon -i $HOSTNAME --inject-monmap $MAPFILE 2>/dev/null
}

ceph_mon_map_show()
{
    ceph_mon_map_create $1
    timeout $SRVTO monmaptool --print $MAPFILE
}

ceph_crush_map_show()
{
    $CEPH osd getcrushmap -o $CRUSHMAPFILE
    crushtool -d $CRUSHMAPFILE -o $CRUSHMAPFILE.print
    cat $CRUSHMAPFILE.print
}

ceph_mon_store_renew()
{
    local mon_pth=/var/lib/ceph/mon/ceph-$HOSTNAME
    local store_pth=${mon_pth}/store.db
    MountOtherPartition
    if [ -e /mnt/target${store_pth}/CURRENT -a -e ${store_pth}/CURRENT ] ; then
        if [ /mnt/target${store_pth}/CURRENT -nt ${store_pth}/CURRENT ] ; then
            rm -rf ${store_pth}.bak
            mv ${store_pth} ${store_pth}.bak
            rsync -ar /mnt/target${store_pth} ${mon_pth}/
        elif [ /mnt/target${store_pth}/CURRENT -ot ${store_pth}/CURRENT ] ; then
            rm -rf /mnt/target${store_pth}.bak
            mv /mnt/target${store_pth} /mnt/target${store_pth}.bak
            rsync -ar ${store_pth} /mnt/target${mon_pth}/
        fi
    fi
    sync
    umount /mnt/target
}

ceph_mon_map_renew()
{
    local ip=$1
    local old_hostname=$2
    ceph_mon_map_create $3
    monmaptool --print $MAPFILE | egrep -q "$ip.*$HOSTNAME"
    if [ $? -eq 0 ] ; then
        echo "mon node exists"
    else
        if [ -n "$old_hostname" -a "$old_hostname" != "$HOSTNAME" ] ; then
            # hostname change
            sudo -u ceph monmaptool --rm $old_hostname $MAPFILE | grep monmaptool
        else
            # ip change
            sudo -u ceph monmaptool --rm $HOSTNAME $MAPFILE | grep monmaptool
        fi
        sudo -u ceph monmaptool --add $HOSTNAME $ip:6789 $MAPFILE | grep monmaptool
        ceph_mon_map_inject
    fi
}

ceph_mon_map_remove()
{
    local conf=$1
    local peers=$2

    ceph_mon_map_create $conf
    IFS=',' read -a peer_array <<<"$peers"
    declare -p peer_array > /dev/null
    for peer_entry in "${peer_array[@]}" ; do
        if [ -n "$peer_entry" ] ; then
            sudo -u ceph monmaptool --rm $peer_entry $MAPFILE | grep monmaptool
        fi
    done
    ceph_mon_map_inject
}

ceph_bootstrap_mon_ip()
{
    ceph_mon_map_create
    local ip=$(monmaptool --print $MAPFILE | grep $HOSTNAME | awk -F' ' '{print $2}' | awk -F':' '{print $1}' | tr -d '\n')
    if [ "$ip" == "[v2" -o "$ip" == "v1" ] ; then
        ip=$(monmaptool --print $MAPFILE | grep "6789.*$HOSTNAME" | awk -F':' '{print $3}' | tr -d '\n')
    fi
    echo -n $ip
}

# mon IPs from this node's running mon (admin socket: no quorum needed)
ceph_mon_local_iplist()
{
    $CEPH daemon mon.$HOSTNAME mon_status 2>/dev/null | jq -r '.monmap.mons[].public_addr // empty' | cut -d: -f1 | paste -sd, - | tr -d '\n'
}

ceph_mon_map_iplist()
{
    ceph_mon_map_create $1
    local iplist=$(monmaptool --print $MAPFILE | grep 6789 | awk -F' ' '{print $2}' | awk -F':' '{print $1}' | tr '\n' ',')
    if echo $iplist | grep -q '\[v2,' ; then
        iplist=$(monmaptool --print $MAPFILE | grep 6789 | awk '{print $2}' | tr '\n' ',')
    elif echo $iplist | grep -q 'v1' ; then
        iplist=$(monmaptool --print $MAPFILE | grep 6789 | awk -F' ' '{print $2}' | awk -F':' '{print $2}' | tr '\n' ',')
    fi
    echo -n $iplist
}

# Where the cluster's fsid is recorded; CONFIG_MIGRATE'd by the ceph module.
CEPH_FSID_FILE=${CEPH_FSID_FILE:-/etc/cube/cos/ceph/fsid}

# The fsid every cluster carried before it was derived per install (#1490).
CEPH_LEGACY_FSID=c6e64c49-09cf-463b-9d1c-b6645b4b3b85

_ceph_fsid_is_uuid()
{
    [[ "$1" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]]
}

# fsid in ceph.conf $1, else in the local mon store.
ceph_fsid_current()
{
    local conf=${1:-/etc/ceph/ceph.conf}
    local fsid=""

    if [ -f "$conf" ] ; then
        fsid=$(awk -F= '/^[[:space:]]*fsid[[:space:]]*=/ {gsub(/[[:space:]]/,"",$2); print $2; exit}' "$conf")
        _ceph_fsid_is_uuid "$fsid" && { echo -n "$fsid" ; return 0 ; }
    fi

    rm -f $MAPFILE
    ceph_mon_map_create >/dev/null 2>&1
    fsid=$(monmaptool --print $MAPFILE 2>/dev/null | awk '/^fsid/ {print $2; exit}')
    _ceph_fsid_is_uuid "$fsid" && { echo -n "$fsid" ; return 0 ; }

    return 1
}

# fsid derived from cluster seed $1; the legacy fsid when the seed is empty.
ceph_fsid_derive()
{
    local seed=$1

    if [ -z "$seed" ] ; then
        Warning "cubesys.seed is empty, using the legacy ceph fsid"
        echo -n "$CEPH_LEGACY_FSID"
        return 0
    fi
    uuidgen --sha1 --namespace @dns --name "$seed.ceph-fsid" | tr -d '[:space:]'
}

# Record fsid $1 once; never overwrites.
ceph_fsid_record()
{
    local fsid=$1
    _ceph_fsid_is_uuid "$fsid" || return 1
    [ -s "$CEPH_FSID_FILE" ] && return 0
    mkdir -p "$(dirname "$CEPH_FSID_FILE")"
    echo -n "$fsid" > "$CEPH_FSID_FILE"
    chmod 0644 "$CEPH_FSID_FILE"
}

# Print this node's fsid: recorded, else existing, else derived from seed $1.
ceph_fsid_resolve()
{
    local seed=$1
    local fsid=""

    if [ -s "$CEPH_FSID_FILE" ] ; then
        fsid=$(tr -d '[:space:]' < "$CEPH_FSID_FILE")
    elif ! fsid=$(ceph_fsid_current) ; then
        fsid=$(ceph_fsid_derive "$seed")
    fi

    _ceph_fsid_is_uuid "$fsid" || return 1
    ceph_fsid_record "$fsid" || return 1
    echo -n "$fsid"
}

# Post-migrate: record the fsid the pre-upgrade root at $1 carries.
ceph_fsid_migrate()
{
    local prev=$1
    local fsid=""

    [ -s "$CEPH_FSID_FILE" ] && return 0
    fsid=$(ceph_fsid_current "$prev/etc/ceph/ceph.conf") || fsid=$CEPH_LEGACY_FSID
    ceph_fsid_record "$fsid"
}

ceph_mon_map_hosts()
{
    ceph_mon_map_create $1
    local hosts=$(monmaptool --print $MAPFILE | grep 6789 | awk -F' ' '{print $3}' | cut -c 5- | tr '\n' ',')
    echo -n $hosts
}

ceph_mds_map_iplist()
{
    ceph_mon_map_create $1
    local iplist=$(monmaptool --print $MAPFILE | grep -v $HOSTNAME | grep 6789 | awk -F' ' '{print $2}' | awk -F':' '{print $1}' | tr '\n' ',')
    if echo $iplist | grep -q '\[v2,' ; then
        iplist=$(monmaptool --print $MAPFILE | grep -v $HOSTNAME | grep 6789 | awk '{print $2}' | tr '\n' ',')
    elif echo $iplist | grep -q 'v1' ; then
        iplist=$(monmaptool --print $MAPFILE | grep -v $HOSTNAME | grep 6789 | awk -F' ' '{print $2}' | awk -F':' '{print $2}' | tr '\n' ',')
    fi
    echo -n $iplist
}

ceph_mds_map_hosts()
{
    local monhosts=($(ceph_mon_map_hosts | tr ',' ' '))
    local mdshosts=
    for (( i=0 ; i<${#monhosts[@]} ; i++ )) ; do
        if [ "x$HOSTNAME" = "x${monhosts[$i]}" ] ; then
            continue
        else
            mdshosts+="${monhosts[$i]},"
        fi
    done
    echo -n ${mdshosts%,}
}

# Data-movement hold only (no pause/nodown), safe from a booting node.
# No-op without a mon quorum.
ceph_hold_data_movement()
{
    $CEPH -s >/dev/null 2>&1 || return 0
    Quiet $CEPH osd set noout
    Quiet $CEPH osd set norecover
    Quiet $CEPH osd set norebalance
    Quiet $CEPH osd set nobackfill
}

# Master boot commit: hold data movement while storage is degraded (peers'
# OSDs not back yet). cube_cluster_start_node's ceph_leave_maintenance lifts
# it once all OSDs are up. No-op without a mon quorum.
ceph_hold_if_degraded()
{
    ceph_storage_degraded || return 0
    log_info "ceph: storage degraded at boot, holding data movement"
    ceph_hold_data_movement
}

ceph_enter_maintenance()
{
    Quiet $CEPH osd set noout
    Quiet $CEPH osd set norecover
    Quiet $CEPH osd set norebalance
    Quiet $CEPH osd set nobackfill
    Quiet $CEPH osd set nodown
    Quiet $CEPH osd set pause
}

# Wait (bounded) for all OSDs stably up. Gotcha: under `nodown` the osdmap
# reads all-up while stale, so first wait for a real down before trusting it.
ceph_wait_all_osds_up()
{
    # wall-clock bound; stop early once the up count has not grown for 5 min,
    # so one OSD that never returns does not hold recovery for the whole bound
    local deadline=$((SECONDS + ${1:-1800})) saw_down=0 stable=0 need d t u
    local last_up=-1 last_change=$SECONDS
    while [ $SECONDS -lt $deadline ] ; do
        d=$($CEPH status -f json 2>/dev/null)
        t=$(echo "$d" | jq -r .osdmap.num_osds 2>/dev/null)
        u=$(echo "$d" | jq -r .osdmap.num_up_osds 2>/dev/null)
        if [ -n "$t" ] && [ "$t" != "null" ] && [ -n "$u" ] ; then
            if [ "$u" -lt "$t" ] ; then
                saw_down=1 ; stable=0            # a real down: map is now truthful
                if [ "$u" != "$last_up" ] ; then
                    last_up=$u ; last_change=$SECONDS
                elif [ $((SECONDS - last_change)) -ge 300 ] ; then
                    log_warning "ceph: $((t - u)) of $t OSDs still down after 5 min without progress, proceeding"
                    return 0
                fi
            else
                stable=$((stable+1))
                # after a real down, 20s stable is enough; else 60s to skip stale window
                [ "$saw_down" = 1 ] && need=4 || need=12
                [ $stable -ge $need ] && return 0
            fi
        fi
        sleep 5
    done
    return 0   # bounded: proceed even if not all up, never block boot
}

# Lift the data-movement suppressors, only once all OSDs are back (avoids
# needless rebalance/backfill on a clean power-cycle).
ceph_finish_maintenance()
{
    ceph_wait_all_osds_up 1800
    sleep 15   # let PGs peer after the last OSD rejoined
    Quiet $CEPH osd unset norecover
    Quiet $CEPH osd unset norebalance
    Quiet $CEPH osd unset nobackfill
    Quiet $CEPH osd unset noout
}

# Lift ONLY the client-I/O blocks (pause, nodown) that cluster poweroff set, as
# early in the boot as the mons will answer. Deliberately not the full
# ceph_leave_maintenance: that also schedules ceph_finish_maintenance, which
# clears noout -- fine at cluster start, wrong mid-roll (see the rolling-op
# guard note below). Idempotent and cheap: a no-op when the flags are not set.
#
# nodown has to go too, not just pause: under nodown the osdmap reads all-up
# while stale (see ceph_wait_all_osds_up), so clients and the MDS aim I/O at
# OSDs that have not booted yet and block on them -- that stale map is what
# stalled ceph_fs_mds_init. Clearing it only makes the map truthful; the costly
# consequences stay blocked, because noout/nobackfill/norebalance/norecover are
# untouched here, so nothing is marked out and nothing re-replicates. On a large
# cluster this marks proportionally more OSDs down while they come up, which is
# map churn, not data movement -- and it is the same two flags
# ceph_leave_maintenance already clears on every boot, just earlier.
ceph_unpause_client_io()
{
    $CEPH -s >/dev/null 2>&1 || return 0
    $CEPH osd dump 2>/dev/null | grep -qE '^flags.*(pauserd|pausewr|nodown)' || return 0
    log_info "ceph: lifting client-I/O pause left by cluster poweroff"
    Quiet -n $CEPH osd unset pause
    Quiet -n $CEPH osd unset nodown
}

ceph_leave_maintenance()
{
    # unblock client I/O immediately so the cluster is usable on boot
    Quiet $CEPH osd unset pause
    Quiet $CEPH osd unset nodown
    # defer lifting noout/norebalance/nobackfill/norecover until all OSDs are
    # back; backgrounded so it never gates the boot
    nohup bash -c "$HEX_SDK ceph_finish_maintenance" >/dev/null 2>&1 &
}

# hand the active MDS to a standby before the node goes down; the co-located
# mon dying otherwise defers failover ~60s (a multi-minute cephfs stall)
ceph_mds_evacuate_host()
{
    local host=${1:-$(hostname)}
    # single-node cluster: no standby to fail over to (cephfs unavoidably goes
    # down with the sole node's reboot), so there is nothing to evacuate
    [ "$(cubectl node list 2>/dev/null | wc -l)" -le 1 ] && return 0
    local active=$($CEPH mds stat 2>/dev/null | grep -oE '\{[0-9]+=[^=]+=up:active' | sed -E 's/.*=([^=]+)=up:active/\1/' | head -1)
    [ -n "$active" ] || return 0
    if [ "$active" = "$host" ] && $CEPH mds stat 2>/dev/null | grep -q up:standby ; then
        log_info "ceph_mds_evacuate_host: failing active MDS $active off $host before reboot"
        Quiet $CEPH mds fail "$active"
        local i now
        for i in $(seq 1 30) ; do
            now=$($CEPH mds stat 2>/dev/null | grep -oE '\{[0-9]+=[^=]+=up:active' | sed -E 's/.*=([^=]+)=up:active/\1/' | head -1)
            [ -n "$now" ] && [ "$now" != "$host" ] && { log_info "ceph_mds_evacuate_host: MDS active on $now"; return 0 ; }
            sleep 1
        done
        log_warning "ceph_mds_evacuate_host: no standby took over within 30s"
    fi
    return 0
}

# mon_osd_down_out_interval: the usual value and the roll's. Kept only in the
# central config (section global); a ceph.conf line would beat it.
CEPH_DOWN_OUT_USUAL=20
CEPH_DOWN_OUT_ROLL=3600

# The central (global) value, empty when unset; rc 1 when the mons do not answer.
_ceph_down_out_central()
{
    local dump
    dump=$($CEPH config dump -f json 2>/dev/null) && [ -n "$dump" ] || return 1
    echo "$dump" | jq -r 'first(.[] | select(.section == "global" and .name == "mon_osd_down_out_interval") | .value) // empty' 2>/dev/null
}

_ceph_quorum_mons() { $CEPH quorum_status -f json 2>/dev/null | jq -r '.quorum_names[]?' 2>/dev/null ; }

# The value mon.$1 runs with, asked from the mon itself ("ceph config get" shows
# only the central one, "config show" the mgr's copy).
_ceph_down_out_effective()
{
    $CEPH tell mon.$1 config get mon_osd_down_out_interval 2>/dev/null | jq -r '.mon_osd_down_out_interval // empty' 2>/dev/null
}

# True unless it is certain that no roll holds the interval.
_ceph_down_out_roll_held()
{
    [ -e "${ROLLING_RECOVER_MARKER:-/store/rolling_recover}" ] && return 0
    timeout -k 5 5 mountpoint -q /mnt/cephfs || return 0
    local job=${ROLLING_JOB:-/mnt/cephfs/rolling/job.json} state
    timeout -k 5 5 test -e "$job" || return 1
    state=$(timeout -k 5 5 jq -r '.state // ""' "$job" 2>/dev/null) || return 0
    [ "$state" = running ]
}

# Seed the usual interval where none is set (fresh install, upgrade from a
# release that kept it in ceph.conf) and drop a roll value no roll holds any
# more. A running roll's value and an operator's own are left alone.
ceph_down_out_interval_sync()
{
    local cur
    cur=$(_ceph_down_out_central) || return 1
    case "$cur" in
        "") ;;
        $CEPH_DOWN_OUT_ROLL)
            _ceph_down_out_roll_held && return 0
            log_warning "ceph: mon_osd_down_out_interval=$cur with no active roll, restoring $CEPH_DOWN_OUT_USUAL" ;;
        *) return 0 ;;
    esac
    Quiet $CEPH config set global mon_osd_down_out_interval $CEPH_DOWN_OUT_USUAL
}

# Make every mon in quorum run the roll's interval. A mon started with an older
# ceph.conf keeps that file's 20: override it at runtime, which lasts until its
# node reboots into a release without the line.
_ceph_down_out_roll_verify()
{
    local m v try=0 mons=$(_ceph_quorum_mons)
    [ -n "$mons" ] || log_warning "ceph: no mon quorum, cannot verify mon_osd_down_out_interval for the roll"
    for m in $mons ; do
        v=$(_ceph_down_out_effective $m)
        # the central value takes a moment to reach the peons
        while [ "$v" != "$CEPH_DOWN_OUT_ROLL" ] && [ $try -lt 3 ] ; do
            try=$((try+1)) ; sleep 1
            v=$(_ceph_down_out_effective $m)
        done
        [ "$v" = "$CEPH_DOWN_OUT_ROLL" ] && continue
        Quiet -n $CEPH tell mon.$m config set mon_osd_down_out_interval $CEPH_DOWN_OUT_ROLL
        log_info "ceph: mon.$m ran mon_osd_down_out_interval=${v:-unknown}, overridden for the roll"
        v=$(_ceph_down_out_effective $m)
        [ "$v" = "$CEPH_DOWN_OUT_ROLL" ] ||
            log_warning "ceph: mon.$m uses mon_osd_down_out_interval=${v:-unknown}, not $CEPH_DOWN_OUT_ROLL; OSDs of a rebooting node may be marked out"
    done
    return 0
}

# rolling-op guard: raise mon_osd_down_out_interval so a rebooting node's OSDs
# stay 'in' (no re-replication churn, I/O keeps flowing). Config value, not
# 'noout' -- ceph_leave_maintenance on every boot would clear noout mid-roll.
ceph_enter_rolling()
{
    Quiet -n $CEPH config set global mon_osd_down_out_interval $CEPH_DOWN_OUT_ROLL
    _ceph_down_out_roll_verify
    # Mark the cluster as rolling so background auto-repair stands down; the roll
    # owns service state while it runs. Idempotent, re-set at each relay step.
    cluster_rolling_marker_set
}

# Lift the rolling guard -- back to the usual interval (removing the key would
# give ceph's 600s). Instant (no wait), so it's safe to call on completion, pause
# or abort; the relay re-sets it on resume.
ceph_leave_rolling()
{
    cluster_rolling_marker_clear
    local m
    Quiet -n $CEPH config set global mon_osd_down_out_interval $CEPH_DOWN_OUT_USUAL
    for m in $(_ceph_quorum_mons) ; do
        Quiet -n $CEPH tell mon.$m config unset mon_osd_down_out_interval
    done
    # No release finalization here. It belongs to config_ceph.cpp's Commit(), which is
    # the only caller that runs on *every* node -- and on a web-scale cluster the node
    # holding the last old-release OSDs is a storage node, which never drives a roll.
}

# ---------------------------------------------------------------------------
# release gates for a rolling major upgrade
#
# Ceph's documented non-cephadm upgrade order is mon -> mgr -> osd -> mds -> rgw,
# each tier fully on the new release before the next tier is restarted, and only
# then `ceph osd require-osd-release`.
#
# CubeCOS cannot upgrade a tier at a time. The A/B partition switch reboots a
# whole node, so every daemon on that node changes release together and the
# cluster necessarily runs mixed for the length of the roll. Ceph supports that
# -- mixed-version operation during an upgrade is the documented steady state.
# What it does not support is running a *cluster-wide* step early.
#
# So the order is enforced in two different places, and it matters which is which:
#
#   - within a node, config_ceph.cpp starts the daemons in the documented order
#     and waits for the local mon to join quorum before the mgr comes up;
#   - across the cluster, the one step that is cluster-scoped and effectively
#     irreversible -- require-osd-release -- is gated here, by
#     ceph_finalize_release.
#
# Note what is deliberately NOT gated: a node's OSDs coming up. Holding them down
# until every other node has upgraded would, on a 3-node cluster, mean two thirds
# of the OSDs are down at the moment the second node reboots, which takes pools
# below min_size and stops client I/O. Ceph's ordering advice assumes you restart
# a tier across all hosts in minutes; an A/B roll takes a node out for the length
# of a reboot and a firmware switch. Local OSDs come straight back up, mixed
# version, exactly as ceph intends during an upgrade.
CEPH_TARGET_RELEASE=tentacle


# The release name out of each ceph version string on stdin. Squid prints
# `ceph version 19.2.7 (<sha>) squid (stable)`; tentacle appends the build type,
# `ceph version 20.2.5 (<sha>) tentacle (stable - RelWithDebInfo)`, and a cluster
# halfway through an upgrade reports both forms at once.
_ceph_release_name()
{
    sed -nE 's/.*\)[[:space:]]+([a-z]+)[[:space:]]+\(stable( - [^)]*)?\).*/\1/p'
}

# Release names currently running in one daemon tier (mon|mgr|osd|mds|rgw).
# Empty when nothing of that kind runs, or when the mon cannot be reached.
ceph_tier_releases()
{
    local tier=${1:-mon}
    $CEPH versions -f json 2>/dev/null \
        | jq -r --arg t "$tier" '.[$t] // {} | keys[]' 2>/dev/null \
        | _ceph_release_name \
        | sort -u
}

# 0 while the MDS tier runs more than one release. This node's own ceph-mds binary
# is counted too: ceph_fs_mds_init asks straight after starting the local MDS, which
# has usually not registered with the mon yet, and on the first node into a new
# release that daemon is the only thing making the tier mixed.
ceph_mds_tier_mixed()
{
    local mine=$(ceph-mds --version 2>/dev/null | _ceph_release_name)
    [ "$( { ceph_tier_releases mds ; echo "$mine" ; } | sed '/^$/d' | sort -u | wc -l)" -gt 1 ]
}

# 0 once the monmap itself has been pinned to the target release. This is the
# check the upgrade docs name (`ceph mon dump | grep min_mon_release`), and it is
# strictly stronger than asking whether the mons are running the new binaries:
# they can all be on reef while min_mon_release still reads quincy, because the
# monmap only advances once every mon in the quorum has been seen on the new
# release. That gap is the whole reason finalization is gated rather than assumed.
ceph_mon_release_pinned()
{
    local want=${1:-$CEPH_TARGET_RELEASE}
    $CEPH mon dump 2>/dev/null | grep -q "min_mon_release .*($want)"
}

# Complete a major upgrade by pinning require-osd-release.
#
# This is the last step of ceph's documented upgrade procedure and the only one
# that is both cluster-wide and effectively irreversible -- it disallows
# pre-$rel OSDs from rejoining and switches on the release's new on-disk
# behaviour -- so it is gated hard and left until every other tier is done.
#
# Idempotent and cheap, so it is safe to call from every ceph commit as well as
# from the end of a roll. It does nothing at all unless:
#   - a cluster answers (so it is a no-op during FTS), and
#   - every OSD reports the same release (so it is a no-op for the whole of a
#     rolling upgrade, right up until the last node is done), and
#   - the monmap has already advanced to that release. `ceph osd
#     require-osd-release` is refused while the mons are behind, and the caller
#     this replaced took the refusal as success and never retried, which is how
#     a rolled cluster could end up running reef with require_osd_release still
#     reading quincy.
ceph_finalize_release()
{
    local rel
    # rc 0 = the release is pinned (we just did it, or it already was), so the
    #        caller may retire its upgrade marker
    # rc 1 = not yet -- no cluster, a mixed OSD tier, mons still behind, or the pin
    #        failed. The caller keeps its marker and the next commit tries again.
    $CEPH -s >/dev/null 2>&1 || return 1

    rel=$(ceph_tier_releases osd)
    [ -n "$rel" ] && [ "$(echo "$rel" | wc -l)" = "1" ] || return 1

    ceph_mon_release_pinned "$rel" || return 1

    $CEPH osd dump 2>/dev/null | grep -q "require_osd_release $rel" && return 0

    log_info "ceph_finalize_release: pinning require-osd-release to $rel"
    Quiet $CEPH osd require-osd-release "$rel" --yes-i-really-mean-it
    # confirm rather than trusting the command's own exit status
    $CEPH osd dump 2>/dev/null | grep -q "require_osd_release $rel"
}

ceph_maintenance_status()
{
    if $($CEPH osd stat | grep -q noout) ; then
        echo "in maintenance mode"
    else
        echo "in production mode"
    fi
}

ceph_create_cachepool()
{
    local backpool=${1:-$BUILTIN_BACKPOOL}

    if [ "$backpool" = "$BUILTIN_BACKPOOL" ] ; then
        local cachepool=$BUILTIN_CACHEPOOL
    else
        local cachepool=${backpool%-pool}-cache
    fi
    local size=$($CEPH osd pool get $backpool size -f json | jq .size)
    # An empty size drops an argument below and ceph_create_pool falls back to
    # 3 replicas, more than a one-host cluster has (#883).
    if ! [[ "$size" =~ ^[1-9][0-9]*$ ]] ; then
        echo "Error: cannot read the replica size of $backpool, not creating $cachepool" >&2
        return 1
    fi
    local osnd=$($CEPH osd df $backpool | grep up | wc -l)
    local app=$($CEPH osd pool ls detail | grep "^pool [0-9]* '$backpool' " | grep -o "application .*" | cut -d" " -f2)
    if [ "$osnd" -gt 100 -a "$size" -gt 2 ] ; then
        ((size --))
    fi

    ceph_create_pool "$cachepool" "$app" "$size"
    # ceph_create_pool cannot set size 1 (mon_allow_pool_size_one is off)
    Quiet -n ceph_adjust_pool_size "$cachepool" $size
    local pgs=$($CEPH osd pool get $backpool pg_num -f json | jq -r .pg_num)
    Quiet -n $CEPH osd pool set $cachepool pg_num $pgs  --yes-i-really-mean-it
    Quiet -n $CEPH osd pool set $cachepool pgp_num $pgs
}

ceph_create_pool()
{
    local volume=${1:-$BUILTIN_BACKPOOL}
    local app=${2:-rbd}
    local size=${3:-3}

    # pg number will update with cron job
    $CEPH osd pool create $volume 1 >/dev/null 2>&1 || true
    for i in {1..15} ; do
        if $CEPH osd pool ls | grep -q $volume ; then
            break
        else
            sleep 1
        fi
    done
    $CEPH osd pool set $volume size $size >/dev/null 2>&1 || true
    for i in {1..15} ; do
        if [ $($CEPH -s | grep creating -c) -gt 0 ] ; then
            sleep 1
        else
            break
        fi
    done
    Quiet -n $CEPH osd pool application enable $volume $app
}

ceph_create_ec_pool()
{
    local pool=$1
    local profile=$2

    Quiet -n $CEPH osd pool create $pool 1 1 erasure $profile
    Quiet -n $CEPH osd pool application enable $pool rgw
    for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 ; do
        if [ $($CEPH -s | grep creating -c) -gt 0 ] ; then
            sleep 1
        else
            break
        fi
    done
}

ceph_convert_to_ec_pool()
{
    local pool=$1
    local chunks=$2
    local parity=$3
    local ec_profile=$($CEPH osd pool get $pool erasure_code_profile 2>/dev/null | awk '{print $2}')
    local old_chunks=$(echo $ec_profile | awk -F'-' '{print $3}')
    local old_parity=$(echo $ec_profile | awk -F'-' '{print $4}')

    if [ "$old_chunks" != "$chunks" ] || [ "$old_parity" != "$parity" ] ; then
        local profile=ec-$(/usr/bin/uuid | fold -w 8 | head -n 1)-$chunks-$parity

        $CEPH osd erasure-code-profile set $profile k=$chunks m=$parity
        ceph_create_ec_pool $pool.new $profile
        timeout 1800 rados cppool $pool $pool.new 2>/dev/null || true
        $CEPH osd pool rename $pool $pool.$profile.orig
        $CEPH osd pool rename $pool.new $pool
    fi
}

ceph_adjust_pool_size()
{
    local pool_name=$1
    local size=${2:-3}
    local min_size=$(expr $size - 1)
    local type=${3:-rf}

    if [[ "$pool_name" =~ "-pool" || "$pool_name" =~ "-cache" ]] ; then
        local bucket=$(echo $pool_name | sed -e 's/-pool$//' -e 's/-cache$//')
    else
        local bucket="default"
    fi

    local host_num=$($CEPH osd crush ls $bucket | sort | uniq | wc -l)

    if [ "$type" == "ec" ] ; then
        if [ "$(expr $size + $min_size)" -gt "$host_num" ] || [ "$size" -eq 1 ] ; then
            echo "can't set EC when there are no enough hosts, rollback to RF pool"
            type=rf
        fi
    fi

    if [ $min_size -eq 0 ] ; then
        min_size=1
    fi

    $CEPH config set global mon_allow_pool_size_one true
    case $type in
        rf)
            echo "set ceph pool $pool_name (size, min_size) to ($size, $min_size)"
            $CEPH osd pool set $pool_name size $size --yes-i-really-mean-it 2>/dev/null || true
            local cur_min_size=
            for i in {1..15} ; do
                $CEPH osd pool set $pool_name min_size $min_size 2>/dev/null || true
                cur_min_size=$($CEPH osd pool get $pool_name min_size -f json 2>/dev/null | jq -r .min_size) || true
                [ "$cur_min_size" == "$min_size" ] && break
                sleep 1
            done
            if [ "$cur_min_size" != "$min_size" ] ; then
                log_error "ceph_adjust_pool_size: $pool_name: failed to set min_size to $min_size (currently ${cur_min_size:-unknown})"
            fi
            ;;
        ec)
            echo "set ceph ec pool $pool_name (chunks, parity) to ($size, $min_size)"
            ceph_convert_to_ec_pool $pool_name $size $min_size
            ;;
    esac
    $CEPH config set global mon_allow_pool_size_one false
    $CEPH config rm global mon_allow_pool_size_one
}

ceph_pool_replicate_init()
{
    local hosts=$($CEPH osd tree -f json | jq '[ .nodes[] | select(.type=="host") ] | length' 2>/dev/null)
    local size=1

    if [ -n "$hosts" ] ; then
        if [ $hosts -ge 3 ] ; then
            size=3
        else
            size=$hosts
        fi
    fi

    ceph_pool_replicate_set $size
}

# default size/min_size for pools created outside ceph_create_pool
ceph_pool_default_size_set()
{
    local size=${1:-3}
    # same rule as ceph_adjust_pool_size: min_size = size - 1, at least 1
    local min=$((size - 1))
    [ $min -lt 1 ] && min=1
    Quiet $CEPH config set global osd_pool_default_size $size
    Quiet $CEPH config set global osd_pool_default_min_size $min
}

# first bootstrap or an upgrade from ceph.conf-held defaults: seed the central
# default from the OSD hosts (1 during master-first FTS); set_ready raises it
ceph_pool_default_size_sync()
{
    $CEPH config dump -f json 2>/dev/null | jq -e '.[] | select(.name == "osd_pool_default_size")' >/dev/null && return 0
    local hosts=$($CEPH osd tree -f json 2>/dev/null | jq '[ .nodes[] | select(.type=="host") ] | length' 2>/dev/null)
    [ -n "$hosts" ] && [ "$hosts" -gt 0 ] || return 0
    [ $hosts -gt 3 ] && hosts=3
    ceph_pool_default_size_set $hosts
}

ceph_pool_replicate_set()
{
    local size=${1:-3}
    local cachesize=
    [ $size -gt 1 ] && cachesize=2 || cachesize=1
    [ $size -gt 1 ] || $CEPH config set global mon_allow_pool_size_one true
    for P in $($CEPH osd pool ls) ; do
        case $P in
            default.rgw.buckets.data)
                ceph_adjust_pool_size $P $size ec
                ;;
            $BUILTIN_CACHEPOOL|$BUILTIN_EPHEMERAL|*-cache)
                ceph_adjust_pool_size $P $cachesize
                ;;
            # a tiered pool (<group>-ssd) is a peer of its base pool, not of a
            # cache pool: it carries user volumes, so it takes the same RF as
            # the base pool that ceph_create_group_ssdpool sized it from.
            *-ssd)
                ceph_adjust_pool_size $P $size
                ;;
            *)
                ceph_adjust_pool_size $P $size
                ;;
        esac
    done
    [ $size -gt 1 ] || $CEPH config set global mon_allow_pool_size_one false
    ceph_pool_default_size_set $size
}

ceph_pool_autoscale_set()
{
    local state=$1

    for p in $($CEPH osd pool ls) ; do
        local mode=$($CEPH osd pool get $p pg_autoscale_mode | awk '{print $2}' | tr -d '\n')
        if [ "$mode" != "$state" ] ; then
            echo "set pool '$p' autoscale $state"
            Quiet -n $CEPH osd pool set $p pg_autoscale_mode $state
        fi
    done
}

ceph_adjust_pool_pg()
{
    local pool_name=$1
    local data_pct=$2
    local pg_osd=200
    local mode=$($CEPH osd pool get $pool_name pg_autoscale_mode | awk '{print $2}' | tr -d '\n')

    if [ "$mode" != "on" ] ; then
        local osd_num=$($CEPH osd stat | awk '{print $3}')
        local opts=$($CEPH osd pool get $pool_name all -f json)
        local size=$(jq -r '.size // empty' <<< "$opts")
        # unset on most pools; cephfs metadata carries pg_num_min 16, .mgr pg_num_max 32
        local pg_min=$(jq -r '.pg_num_min // empty' <<< "$opts")
        local pg_max=$(jq -r '.pg_num_max // empty' <<< "$opts")

        # an empty or zero value here would end up as an empty pg_num below,
        # which ceph rejects with EINVAL
        if ! [[ "$osd_num" =~ ^[1-9][0-9]*$ && "$size" =~ ^[1-9][0-9]*$ ]] ; then
            echo "Error: cannot size pool '$pool_name' (up OSDs '${osd_num:-?}', size '${size:-?}')" >&2
            return 1
        fi

        local pg=$(( ($pg_osd * $osd_num * $data_pct) / ($size * 1000) ))
        if [ $pg -eq 0 ] ; then
            pg=$osd_num
        fi

        local pg_p2=$(echo "x=l($pg)/l(2) ; scale=0 ; 2^((x+0.5)/1)" | bc -l)
        if ! [[ "$pg_p2" =~ ^[1-9][0-9]*$ ]] ; then
            echo "Error: cannot compute pg number for pool '$pool_name' from $pg" >&2
            return 1
        fi
        # ceph rejects a pg_num outside the pool's own bounds with EINVAL
        if [[ "$pg_min" =~ ^[1-9][0-9]*$ ]] && [ $pg_p2 -lt $pg_min ] ; then
            pg_p2=$pg_min
        fi
        if [[ "$pg_max" =~ ^[1-9][0-9]*$ ]] && [ $pg_p2 -gt $pg_max ] ; then
            pg_p2=$pg_max
        fi

        echo "set pool '$pool_name' pg number to $pg_p2"
        # not Quiet -n: that forces rc 0 and hides ceph's error, so a rejected
        # pg_num (e.g. a pool flagged nopgchange) would read as success
        Quiet $CEPH osd pool set $pool_name pg_num $pg_p2 --yes-i-really-mean-it || return 1
        Quiet $CEPH osd pool set $pool_name pgp_num $pg_p2 || return 1
    fi
}

ceph_adjust_cache_flush_bytes()
{
    [ "x$(ceph_osd_test_cache)" = "xon" ] || return 0

    for cp in $BUILTIN_CACHEPOOL $($CEPH osd pool ls | grep "[-]cache") ; do
        if $CEPH osd pool get $cp target_max_bytes >/dev/null 2>&1 ; then
            local cache_sz=$(ceph_osd_get_cache_size $cp)
            [ -n "$cache_sz" ] && Quiet -n $CEPH osd pool set $cp target_max_bytes $cache_sz
        fi
    done
    Quiet -n $CEPH health mute CACHE_POOL_NEAR_FULL
}

ceph_adjust_pgs()
{
    local rc=0

    # reference: https://ceph.com/pgcalc/
    for p in $($CEPH osd pool ls) ; do
        case $p in
            # $BUILTIN_CACHEPOOL/userdef-cache 50%: 500
            # FIXME: what to do with variable no. of user-defined pools?
            $BUILTIN_CACHEPOOL|*-cache)
                ceph_adjust_pool_pg $p 100
                ;;
            # a tiered pool (<group>-ssd) holds user volumes just like the base
            # pool it was carved from, so it gets the base pool's share and not
            # the 1-per-mille the catch-all hands to unknown pools.
            $BUILTIN_BACKPOOL|*-pool|*-ssd)
                ceph_adjust_pool_pg $p 400
                ;;
            # others 35%: 350
            k8s-volumes|volume-backups|ephemeral-vms|glance-images)
                ceph_adjust_pool_pg $p 80
                ;;
            rbd)
                ceph_adjust_pool_pg $p 30
                ;;
            # others 5%: 50
            # adjust pg of data and metadata pools for ceph filesystem. Ratio should be 80:20
            # https://ceph.com/planet/cephfs-ideal-pg-ratio-between-metadata-and-data-pools/
            cephfs_data)
                ceph_adjust_pool_pg $p 40
                ;;
            cephfs_metadata)
                ceph_adjust_pool_pg $p 10
                ;;
            # rgw 10%: 100
            default.rgw.buckets.extra)
                ceph_adjust_pool_pg $p 8
                ;;
            default.rgw.buckets.index)
                ceph_adjust_pool_pg $p 16
                ;;
            default.rgw.buckets.data)
                ceph_adjust_pool_pg $p 64
                ;;
            *)
                ceph_adjust_pool_pg $p 1
                ;;
        # case returns the status of the arm it ran: keep going on a failed
        # pool so one rejection does not leave the rest unadjusted
        esac || rc=1
    done
    Quiet -n ceph_adjust_cache_flush_bytes
    return $rc
}

# params:
# $1: device name(e.g.: /dev/sdd)
ceph_osd_zap_disk()
{
    local dev=$1
    local lvm=$(ceph-volume lvm list --format json | jq -r ".[][] | select(.devices[] == \"$dev\").lv_path")
    if [ -e ${lvm:-NOSUCHLVM} ] ; then
        Quiet ceph-volume lvm zap $lvm --destroy
        Quiet dmsetup remove $lvm 2>/dev/null
    else
        Quiet timeout $SRVTO wipefs -a $dev 2>/dev/null
        Quiet timeout $SRVTO sgdisk -Z $dev 2>/dev/null
        Quiet ceph-volume lvm zap $dev --destroy
    fi
}

# list osd-typed disks (mounted)
# ceph-volume raw list, constrained to DAS disks.
#
# ceph-volume raw list limited to DAS disks: an unfiltered scan probes every block
# device and hangs on stray FC/iSCSI SAN LUNs. Raw OSDs are only made on DAS disks.
ceph_volume_raw_list_das()
{
    local devs=$($HEX_SDK storage_list_das_disks) d dev
    local acc=$(mktemp)
    # OSD data lives on a partition and raw list of the whole disk returns {}, so
    # scan each disk's partitions too
    for d in $devs ; do
        for dev in "$d" $(lsblk -pnlo NAME "$d" 2>/dev/null | tail -n +2) ; do
            ceph-volume raw list "$dev" --format json 2>/dev/null >> "$acc"
        done
    done
    jq -s "add // {}" "$acc" 2>/dev/null || echo "{}"
    rm -f "$acc"
}

ceph_osd_list_disk()
{
    local all_devs=
    local blkdevs=$(lsblk -J | jq -r .blockdevices[])
    local raw_devs=$(ceph_volume_raw_list_das | jq -r ".[] | select(.device | startswith(\"/dev/\")).device" | grep -v "/dev/mapper" | sort -u)
    for DEV in $raw_devs ; do
        parent_dev=/dev/$(echo $blkdevs | jq -r ". | select(.children[].name == \"${DEV#/dev/}\").name" 2>/dev/null)
        all_devs+="\n${parent_dev}"
    done
    local lvm_devs=$(ceph-volume lvm list --format json | jq -r ".[][].devices[]")
    [ -z "$lvm_devs" ] || all_devs+="\n$lvm_devs"
    all_devs=$(echo -e "$all_devs" | sort -u)
    echo "$all_devs" | tr "\n" " " | sed -e "s/^ //" -e "s/ $//"
}

# partitions of the DAS disks, one per line: the only place raw OSD meta and data
# partitions are made (partitionPreparedDisks). A probe of every block device
# opens FC/iSCSI/mpath LUNs too, and a read there can block for good (cubecos#2165).
_ceph_das_partitions()
{
    local d
    for d in $($HEX_SDK storage_list_das_disks) ; do
        lsblk -pnlo NAME,TYPE "$d" 2>/dev/null | awk '$2 == "part" { print $1 }'
    done
}

# run a device probe for at most $SRVTO seconds; 124 means it hung, and the
# probe is logged so a stall names its device (cubecos#2165). A probe asleep in
# the block layer can outlive even timeout's KILL, so it writes to a file: given
# the caller's pipe, it would hold the pipe open and the caller would wait on it.
_ceph_probe()
{
    local out=$(mktemp) rc
    timeout -k 5 $SRVTO "$@" >"$out" 2>/dev/null
    rc=$?
    if [ $rc -eq 124 ] || [ $rc -eq 137 ] ; then
        log_error "$* did not return in ${SRVTO}s"
        rc=124
    else
        cat "$out"
    fi
    rm -f "$out"
    return $rc
}

# list osd meta partitions (umount)
ceph_osd_list_meta_partitions()
{
    local parts=$(_ceph_das_partitions) out
    [ -n "$parts" ] || return 0
    out=$(_ceph_probe blkid $parts)
    [ $? -ne 124 ] || return 1
    local metaparts=$(echo "$out" | grep -e 'PARTLABEL=\"cube_meta' | sort | cut -d":" -f1)

    echo -n $metaparts
}

# params:
# $1: device name(e.g.: /dev/sdd)
# $2: nums of meta partitions
# $3: size of meta partition (unit: sectors)
ceph_osd_prepare_bluestore()
{
    local typecode_data="4fbd7e29-9d25-41b8-afd0-062c0ceff05d"
    local typecode_block="cafecafe-9b03-4f30-b4c6-b4b80ceff106"
    local dev=$1
    local part_num=$2
    local part_size=$3
    local type=$4
    local part_symbol=
    local part_dev=

    # a. error handling
    [ -n "$dev" ] || return 1
    [[ "$part_num" =~ ^[0-9]+$ ]] || part_num=1
    [[ "$part_size" =~ ^[0-9]+$ ]] || part_size=409600

    # b. zap and partition osd data device
    Quiet ceph_osd_zap_disk $dev
    i=1
    part_size=$(( $part_size / 2048))

    if [ "$type" == "scsi" ] ; then
        part_symbol=${dev/\/dev\/sd/}
        part_dev="$dev"
    elif [ "$type" == "nvme" ] ; then
        part_symbol=${dev/\/dev\/nvme/}
        part_dev="${dev}p"
    fi

    for (( ; i<=$part_num ; i++ )) ; do
        Quiet sgdisk -n $i:0:+${part_size}M -c $i:"cube_meta_"$part_symbol"_"$i -u 1:$(uuidgen) --mbrtogpt -- $dev
        partprobe $part_dev$i 2>/dev/null || true
        # zero-out 100mb for each partition
        dd if=/dev/zero of=${part_dev}${i} bs=1M count=100 oflag=sync
        Quiet mkfs.xfs -f ${part_dev}${i}
    done
    # c. partition osd block device
    free_size=$(GetFreeSectorsByDisk $dev)
    log_sec=$(lsblk -t -J $dev | jq -r .blockdevices[].\"log-sec\")
    multiplier=$(( $log_sec / 512 ))
    part_size=$(( $free_size / $part_num / 2048 * ${multiplier:-1} ))
    part_num=$(( $part_num * 2 ))
    for (( ; i<=$part_num ; i++ )) ; do
        Quiet sgdisk -n $i:0:+${part_size}M -c $i:"cube_data_"$part_symbol"_"$i -u 1:$(uuidgen) --mbrtogpt -- $dev
        partprobe $part_dev$i 2>/dev/null || true
        # zero-out 100mb for each partition
        dd if=/dev/zero of=${part_dev}${i} bs=1M count=100 oflag=sync
        ceph_bluestore_label_zero ${part_dev}${i}
    done
}

# zero the bluestore label copies Squid keeps at 1/10/100/1000 GiB
ceph_bluestore_label_zero()
{
    local dev=$1
    local size=$(blockdev --getsize64 $dev 2>/dev/null || echo 0)
    local gib
    for gib in 1 10 100 1000 ; do
        [ $(( gib * 1024 * 1024 * 1024 )) -lt $size ] || continue
        dd if=/dev/zero of=$dev bs=1M count=1 seek=$(( gib * 1024 )) oflag=direct conv=notrunc 2>/dev/null
    done
}

# Rebuild a down OSD in place, keeping its id, disk and CRUSH position.
# ceph_osd_rebuild <id> [force]   (force: allow losing size-1 pool data)
ceph_osd_rebuild()
{
    local id=${1#osd.} force=$2
    [[ $id =~ ^[0-9]+$ ]] || { log_error "bad osd id $1" ; return 1 ; }

    local host=$($CEPH osd find $id 2>/dev/null | jq -r .crush_location.host)
    [ "$host" = "$HOSTNAME" ] || { log_error "osd.$id is on ${host:-no host}, not $HOSTNAME" ; return 1 ; }
    [ "$($CEPH osd dump -f json | jq -r ".osds[] | select(.osd == $id) | .up")" = 0 ] || { log_error "osd.$id is up; only a down OSD can be rebuilt" ; return 1 ; }

    # raw map columns: metapart, id, osd uuid, datapart partuuid
    local metapart uuid datapart_uuid datapart lv encrypted
    read -r metapart _ uuid datapart_uuid < <(awk -v id=$id '$2 == id' $CEPH_OSD_MAP 2>/dev/null)
    if [ -n "$metapart" ] ; then
        [ -n "$uuid" ] && [ -n "$datapart_uuid" ] || { log_error "osd.$id has an incomplete entry in $CEPH_OSD_MAP" ; return 1 ; }
        datapart=$(ceph_osd_datapart_resolve "$datapart_uuid") && [ -n "$datapart" ] || { log_error "osd.$id data partition $datapart_uuid not found" ; return 1 ; }
    else
        local lvs=$(ceph-volume lvm list --format json 2>/dev/null)
        lv=$(echo "$lvs" | jq -r --arg id $id '.[$id][]? | select(.type == "block") | .lv_path')
        encrypted=$(echo "$lvs" | jq -r --arg id $id '.[$id][]? | select(.type == "block") | .tags["ceph.encrypted"]')
        [ -n "$lv" ] || { log_error "osd.$id is neither a raw OSD in $CEPH_OSD_MAP nor an LVM OSD" ; return 1 ; }
    fi

    # refuse size-1 pool PGs (pgs_brief: pg ls-by-osd refuses a down OSD)
    local pools pgs single
    if ! pools=$($CEPH osd pool ls detail -f json 2>/dev/null) || ! pgs=$($CEPH pg dump pgs_brief -f json 2>/dev/null) ||
       ! single=$(printf '%s\n%s\n' "$pools" "$pgs" | jq -rs --argjson id $id '
            .[0] as $pools
            | [(.[1] | .pg_stats? // .)[] | select(any((.up + .acting)[]; . == $id)) | .pgid | split(".")[0] | tonumber] as $p
            | $pools[] | select(.size == 1 and ((.pool_id // .pool) as $x | any($p[]; . == $x))) | .pool_name' 2>/dev/null) ; then
        single=
        if [ "$force" != "force" ] ; then
            log_error "cannot read the PG map to check osd.$id for size-1 pools; rerun with force to rebuild anyway"
            return 1
        fi
    fi
    if [ -n "$single" ] && [ "$force" != "force" ] ; then
        log_error "osd.$id holds the only copy of PGs in size-1 pools: $(echo $single); rerun with force to rebuild anyway"
        return 1
    fi

    Quiet $CEPH osd set noout
    systemctl stop ceph-osd@$id 2>/dev/null
    umount -l /var/lib/ceph/osd/ceph-$id 2>/dev/null
    if ! $CEPH osd destroy $id --yes-i-really-mean-it ; then
        Quiet $CEPH osd unset noout
        return 1
    fi

    if [ -n "$metapart" ] ; then
        # wipe the datapart; keep the metapart fs uuid so the id still resolves
        dd if=/dev/zero of=$datapart bs=1M count=100 oflag=sync 2>/dev/null
        ceph_bluestore_label_zero $datapart
        # mkfs this OSD only
        local osd_dir=${CEPH_OSD_DIR:-/var/lib/ceph/osd}/ceph-$id
        if ! mkfs.xfs -f -m uuid=$uuid $metapart >/dev/null || ! $CEPH osd new $uuid $id >/dev/null ||
           ! ceph_osd_remount_one $id || ! echo bluestore > $osd_dir/type ||
           ! chown ceph:ceph $metapart $datapart ||
           ! timeout -k 10 600 ceph-osd -i $id --mkfs --osd-uuid $uuid >/dev/null 2>&1 ||
           ! chown -R ceph:ceph $osd_dir ; then
            log_error "re-creating osd.$id on $metapart failed"
            Quiet $CEPH osd unset noout
            return 1
        fi
        systemctl reset-failed ceph-osd@$id 2>/dev/null
        Quiet systemctl start ceph-osd@$id
    else
        # zap keeps the LV; prepare reuses the id on it (--dmcrypt if encrypted)
        local crypt=
        [ "$encrypted" = 1 ] && crypt=--dmcrypt
        local fsid
        if ! timeout -k 10 300 ceph-volume lvm zap --osd-id $id >/dev/null || ! timeout -k 10 600 ceph-volume lvm prepare --bluestore $crypt --osd-id $id --data $lv >/dev/null ||
           ! fsid=$(ceph-volume lvm list --format json 2>/dev/null | jq -er --arg id $id '.[$id][]? | select(.type == "block") | .tags["ceph.osd_fsid"]') ; then
            log_error "re-creating osd.$id on $lv failed"
            Quiet $CEPH osd unset noout
            return 1
        fi
        # activate this OSD only, not --all
        systemctl reset-failed ceph-osd@$id 2>/dev/null
        Quiet timeout -k 10 300 ceph-volume lvm activate --bluestore $id $fsid
    fi

    local deadline=$((SECONDS + 300))
    while [ $SECONDS -lt $deadline ] ; do
        [ "$($CEPH osd dump -f json | jq -r ".osds[] | select(.osd == $id) | .up")" = 1 ] && break
        sleep 5
    done
    Quiet $CEPH osd unset noout
    [ "$($CEPH osd dump -f json | jq -r ".osds[] | select(.osd == $id) | .up")" = 1 ] || { log_error "osd.$id did not come up after the rebuild" ; return 1 ; }
    log_info "osd.$id rebuilt in place on ${metapart:-$lv}; backfilling from replicas"
}

ceph_osd_down_list()
{
    if [ "$VERBOSE" == "1" ] ; then
        $CEPH osd tree | awk '/ down /{printf "%5s (%s)\n", $4, $2}' | grep osd || /bin/true
        $CEPH osd tree | awk '/ down /{printf "%5s\n", $3}' | grep osd || /bin/true
    else
        $CEPH osd tree | awk '/ down /{print $1}'
    fi
}

# prepare free disks and make them lvm OSDs
# !!!USE WITH CAUTIONS!!!
ceph_osd_add_disk_lvm()
{
    local devs="$*"
    for dev in $devs ; do
        [ -n "$(readlink -e $dev)" ] || continue
        Quiet timeout $SRVTO wipefs -a $dev 2>/dev/null
        if ceph-volume inventory $dev | grep -q -i "available.*true" ; then
            Quiet -n ceph-volume lvm create --bluestore --data $dev
        else
            Quiet -n ceph-volume inventory $dev
        fi
    done
    Quiet -n ceph-volume lvm activate --bluestore --all
    Quiet -n ceph_adjust_cache_flush_bytes
}

# prepare free disks and make them lvm LUKS encrypted OSDs
# !!!USE WITH CAUTIONS!!!
ceph_osd_add_disk_encrypt()
{
    local devs="$*"
    for dev in $devs ; do
        [ -n "$(readlink -e $dev)" ] || continue
        Quiet timeout $SRVTO wipefs -a $dev 2>/dev/null
        if ceph-volume inventory $dev | grep -q -i "available.*true" ; then
            Quiet -n ceph-volume lvm create --dmcrypt --bluestore --data $dev
        else
            Quiet -n ceph-volume inventory $dev
        fi
    done
    Quiet -n ceph-volume lvm activate --bluestore --all
    Quiet -n ceph_adjust_cache_flush_bytes
}

# prepare free disks and make them raw OSDs
# !!!USE WITH CAUTIONS!!!
ceph_osd_add_disk_raw()
{
    local devs="$*"
    for dev in $devs ; do
        [ -n "$(readlink -e $dev)" ] || continue
        PrepareDataDisk $dev
    done
    Quiet -n $HEX_CFG refresh_ceph_osd
    Quiet -n ceph_adjust_cache_flush_bytes
}

# print down/incomplete PGs whose peering waits on any of the given OSDs
ceph_osd_pgs_waiting_on()
{
    local ids=" ${*//osd./} " st pg o
    for st in down incomplete ; do
        $CEPH pg ls $st -f json 2>/dev/null | jq -r '.pg_stats[]? | "\(.pgid) \((.blocked_by // []) | join(" "))"'
    done | sort -u | while read -r pg o ; do
        o="$o $(timeout 30 $CEPH pg $pg query -f json 2>/dev/null | jq -r '[.recovery_state[]? | (.down_osds_we_would_probe // [])[], ((.peering_blocked_by // [])[] | .osd)] | join(" ")')"
        for o in $o ; do
            [[ "$ids" == *" $o "* ]] && { echo $pg ; break ; }
        done
    done
}

# stop and purge OSDs together, unless a PG then waits on one of them for its latest copy
# --lost: purge anyway, marking them lost (accepts losing the writes only they hold)
ceph_osd_force_remove()
{
    local lost=0
    [ "${1:-}" = "--lost" ] && { lost=1 ; shift ; }
    local ids="" up="" id
    for id in ${*//osd./} ; do
        case "$($CEPH osd dump -f json | jq -r ".osds[] | select(.osd == ${id}) | .up")" in
            1) ids="$ids $id" ; up="$up $id" ;;
            0) ids="$ids $id" ;;
        esac
    done
    [ -n "$ids" ] || return 0
    if [ -n "$up" ] && ! Quiet $CEPH osd ok-to-stop $up ; then
        if [ $lost -eq 0 ] ; then
            log_error "Ceph OSDs${up} are not ok to stop (PGs would go inactive), not removing"
            return 1
        fi
        log_warning "Ceph OSDs${up} are not ok to stop (PGs will go inactive), removing them anyway"
    fi

    Quiet $CEPH osd out $ids
    for id in $up ; do
        $CEPH osd down "$id"
        Quiet -n remote_run "$(ceph_osd_host_of $id)" "systemctl stop ceph-osd@${id}"
    done
    # let PGs re-peer without them before deciding
    local t=120
    while [ $t -gt 0 ] && [ "$($CEPH pg ls peering -f json 2>/dev/null | jq '.pg_stats | length')" != "0" ] ; do
        sleep 5 ; t=$((t - 5))
    done
    local pgs="$(ceph_osd_pgs_waiting_on $ids | tr '\n' ' ')"
    if [ -n "$pgs" ] && [ $lost -eq 1 ] ; then
        log_warning "PGs ${pgs}wait on Ceph OSDs${ids} for their latest copy, marking the OSDs lost"
        for id in $ids ; do
            Quiet $CEPH osd lost "$id" --yes-i-really-mean-it
        done
    elif [ -n "$pgs" ] ; then
        log_error "PGs ${pgs}wait on Ceph OSDs${ids} for their latest copy, not purging them"
        for id in $up ; do
            Quiet -n remote_run "$(ceph_osd_host_of $id)" "systemctl start ceph-osd@${id}"
        done
        Quiet $CEPH osd in $ids
        return 1
    fi

    for id in $ids ; do
        ceph_osd_purge "$id" || return 1
    done
    if [ $lost -eq 1 ] ; then
        local st pg pgs=""
        sleep 10
        pgs="$(for st in down incomplete ; do
            $CEPH pg ls $st -f json 2>/dev/null | jq -r '.pg_stats[]?.pgid'
        done | sort -u)"
        [ -n "$pgs" ] && echo "PGs with no complete copy left (each needs 'ceph osd force-create-pg <pg> --yes-i-really-mean-it' to recreate it empty):"
        for pg in $pgs ; do
            echo "  $pg"
            log_error "PG ${pg} has no complete copy left; 'ceph osd force-create-pg ${pg} --yes-i-really-mean-it' recreates it empty"
        done
    fi
}

ceph_osd_host_of()
{
    local host="$(ceph_get_host_by_id $1)"
    if [ "x$host" = "xnull" -o "x$host" = "x" ] ; then
        host=$HOSTNAME
    fi
    echo $host
}

ceph_osd_purge()
{
    # purge an OSD, immediately
    # OSD must already be out

    local osd_id="${1#"osd."}"
    local host="$(ceph_get_host_by_id $osd_id)"
    if [ "x$host" = "xnull" -o "x$host" = "x" ] ; then
        host=$HOSTNAME
    fi

    # ensure the OSD is already out
    local osd_in_status="$($CEPH osd dump --format=json | jq -r ".osds[] | select(.osd == ${osd_id}) | .in")"
    if [[ "$osd_in_status" == "1" ]] ; then
        log_error "Ceph OSD ${osd_id} is still in, not purging"
        return 1
    fi

    $CEPH osd down "$osd_id"
    Quiet -n remote_run "$host" "systemctl stop ceph-osd@${osd_id}"
    Quiet -n $CEPH osd purge "$osd_id" --yes-i-really-mean-it
    Quiet -n remote_run "$host" ceph-volume lvm deactivate "$osd_id"
    Quiet -n remote_run "$host" umount -l "/var/lib/ceph/osd/ceph-${osd_id}"
    Quiet -n remote_run "$host" rmdir "/var/lib/ceph/osd/ceph-${osd_id}"
    if remote_run "$host" "[ -e \"/var/lib/ceph/osd/ceph-${osd_id}\" ]" ; then
        log_error "/var/lib/ceph/osd/ceph-${osd_id} is not fully cleaned up"
        return 1
    fi

    return 0
}

ceph_osd_safe_remove()
{
    # purge drained OSDs once ceph says they are safe to destroy, else retry
    # every minute; on give-up restore all of them and purge none
    # $1: OSD ids, space separated (the OSDs of one disk go together)
    # $2: their original crush weights, in the same order
    # $3: attempt number, at most 30 (30 minutes)
    # $4: last reading "<pgs>:<misplaced+degraded objects>"
    # $5: readings in a row without recovery progress, give up at 5
    # $6: disk whose cleanup job to drop on give-up

    local limit=30
    local stall_limit=5
    local osd_ids="$(echo ${1//osd./})"
    local original_crush_weights="${2:-"0"}"
    local nth_attempt="${3:-"${limit}"}"
    local last_reading="${4:-""}"
    local stalled="${5:-0}"
    local dev="${6:-""}"

    # clean up old jobs
    $HEX_SDK util_cron_delete_every_minute_job "$HEX_SDK ceph_osd_safe_remove \"$osd_ids\" "

    local exec_output=""
    local exec_error=""
    local why_quitting=""
    local pg_count=""
    local id=""
    if ! _hex_function exec_output exec_error \
        $CEPH osd safe-to-destroy $(printf 'osd.%s ' $osd_ids) ; then
        log_info "Ceph OSD ${osd_ids} is not ready to be purged"

        if [ -n "$exec_output" ] ; then
            log_info "$exec_output"
        fi
        if [ -n "$exec_error" ] ; then
            log_error "$exec_error"
        fi

        # a long-dead OSD reports no stats, so safe-to-destroy cannot judge it
        # while other pgs are still moving; with nothing mapped to it there is
        # nothing left to move, so purge it instead of waiting on the stall clock
        if echo "$exec_error" | grep -q "no reported stats" ; then
            local all_dead=1 osd_up osd_pgs
            for id in $osd_ids ; do
                osd_up="$($CEPH osd dump -f json 2>/dev/null | jq -r ".osds[] | select(.osd == ${id}) | .up")"
                osd_pgs="$($CEPH osd df "osd.${id}" -f json 2>/dev/null | jq -r ".nodes[] | select(.id == ${id}) | .pgs")"
                [ "x$osd_up" = "x0" ] && [ "x${osd_pgs:-0}" = "x0" ] || all_dead=0
            done
            if [ $all_dead -eq 1 ] && [ -z "$(ceph_osd_pgs_waiting_on $osd_ids)" ] ; then
                log_info "Ceph OSD ${osd_ids} is down with no pgs mapped and no stats, purging it"
                for id in $osd_ids ; do
                    ceph_osd_purge "$id" || return 1
                done
                return 0
            fi
        fi

        # progress is recovery moving data: fewer misplaced+degraded objects,
        # fewer pgs on the OSDs, or recovery bytes flowing
        local status="$($CEPH -s -f json 2>/dev/null)"
        local objects="$(echo "$status" | jq -r '(.pgmap.misplaced_objects // 0) + (.pgmap.degraded_objects // 0)' 2>/dev/null)"
        local rate="$(echo "$status" | jq -r '.pgmap.recovering_bytes_per_sec // 0' 2>/dev/null)"
        ((nth_attempt++))
        pg_count="$(echo "$exec_error" | egrep -o '[0-9]+ pgs' | tail -1)"
        pg_count="${pg_count%% *}"
        local reading="${pg_count:-0}:${objects:-0}"
        if [[ "$last_reading" =~ ^[0-9]+:[0-9]+$ ]] && [ "${rate%.*}" -le 0 ] 2>/dev/null &&
           [ "${reading%%:*}" -ge "${last_reading%%:*}" ] && [ "${reading##*:}" -ge "${last_reading##*:}" ] ; then
            ((stalled++))
        else
            stalled=0
        fi
        log_info "Ceph OSD ${osd_ids} pgs:objects ${reading}, recovering ${rate:-0} B/s (no progress ${stalled} times)"

        if [ $nth_attempt -gt $limit ] ; then
            why_quitting="timed out moving data from disk"
        elif [ "x$(echo "$status" | jq -r .health.status 2>/dev/null)" = "xHEALTH_ERR" ] ; then
            if [ $nth_attempt -ge 3 ] ; then
                why_quitting="ceph would be in error state without this disk"
            fi
        elif [ $stalled -ge $stall_limit ] ; then
            why_quitting="pgs could not be moved likely due to too few disks or little space in the failure domain"
        fi

        if [ "x$why_quitting" != "x" ] ; then
            # restore every OSD of the disk and drop its cleanup job
            local weights=($original_crush_weights) i=0
            for id in $osd_ids ; do
                systemctl restart "ceph-osd@${id}"
                Quiet $CEPH osd crush reweight "osd.${id}" "${weights[$i]:-0}"
                Quiet $CEPH osd in "$id"
                log_info "Ceph OSD ${id} restored as ${why_quitting}"
                ((i++))
            done
            if [ -n "$dev" ] ; then
                $HEX_SDK util_cron_delete_every_minute_job "$HEX_SDK ceph_osd_remove_disk_cleanup \"$dev\" "
                log_info "removal of disk ${dev} abandoned, none of its OSDs purged"
            fi
        else
            # retry next minute; never sleep inside the every-minute runner,
            # a blocked runner overlaps the next tick and two readings seconds
            # apart look like a stall
            $HEX_SDK util_cron_add_every_minute_job \
                "$HEX_SDK ceph_osd_safe_remove \"$osd_ids\" \"$original_crush_weights\" \"$nth_attempt\" \"$reading\" \"$stalled\" \"$dev\"" \
                "$HEX_SDK ceph_osd_safe_remove \"$osd_ids\" "

            # log it
            log_info "set to try safe removal of Ceph OSD ${osd_ids} with attempt ${nth_attempt}"
        fi

        return 1
    fi

    for id in $osd_ids ; do
        ceph_osd_purge "$id" || return 1
    done
}

# crush reweight an OSD to 0 and mark it out; prints its old crush weight
ceph_osd_drain()
{
    local osd_id=${1#osd.}

    $CEPH osd tree -f json | jq -r ".[][] | select(.name == \"osd.${osd_id}\").crush_weight"
    Quiet $CEPH osd crush reweight "osd.${osd_id}" 0
    Quiet $CEPH osd out $osd_id
}

ceph_osd_remove()
{
    # remove an osd, either in safe mode or force mode
    # safe mode would schedule ceph_osd_safe_remove
    local osd_id=${1#osd.}
    local mode=${2:-safe}

    $CEPH osd df "osd.${osd_id}"
    timeout 600 ceph tell "osd.${osd_id}" compact >/dev/null 2>&1 || true
    if [ "x$mode" != "xsafe" ] ; then
        ceph_osd_force_remove "$osd_id"
        return $?
    fi

    local crush_weight="$(ceph_osd_drain "$osd_id")"
    ceph_osd_safe_remove "$osd_id" "$crush_weight" "1" ""
    return 0
}

ceph_osd_is_osd_purged()
{
    # check if the OSD is fully purged
    local osd_id="${1:-""}"
    if [ -z "$osd_id" ] ; then
        return 0
    fi

    local exec_output=""
    local exec_error=""

    # check if the OSD does not contain any PG
    if ! _hex_function exec_output exec_error ceph osd df "osd.${osd_id}" --format json ; then
        log_info "Ceph OSD ${osd_id} is already removed, ${exec_error}"
        return 0
    fi
    local osd_pg_count="$(echo "$exec_output" | jq -r ".nodes[] | select(.id == ${osd_id}) | .pgs")"
    if [[ "$osd_pg_count" != "0" ]] ; then
        log_info "Ceph OSD ${osd_id} still contains PG"
        return 1
    fi

    # check if the OSD is marked as down
    local osd_up_status="$($CEPH osd dump --format=json | jq -r ".osds[] | select(.osd == ${osd_id}) | .up")"
    if [[ "$osd_up_status" == "1" ]] ; then
        log_info "Ceph OSD ${osd_id} is still up"
        return 1
    fi

    # check if the OSD directory is cleaned up
    local host="$(ceph_get_host_by_id "$osd_id")"
    if remote_run "$host" "[ -e \"/var/lib/ceph/osd/ceph-${osd_id}\" ]" ; then
        log_info "the directory for Ceph OSD ${osd_id} is not cleaned up"
        return 1
    fi

    return 0
}

ceph_osd_remove_disk_cleanup()
{
    # wait until OSDs on the disk are completely purged and remove the disk
    local limit=40
    local dev="$1"
    local nth_attempt="${2:-"${limit}"}"

    # clean up old jobs
    $HEX_SDK util_cron_delete_every_minute_job "$HEX_SDK ceph_osd_remove_disk_cleanup \"$dev\" "

    # check if OSDs are completely purged
    local osd_ids="$(ceph_osd_get_ids "$dev")"
    local osd_id=""
    local are_osds_purged="true"
    for osd_id in $osd_ids ; do
        # an OSD back in means its safe removal gave up and restored the disk
        if [ "x$($CEPH osd dump -f json 2>/dev/null | jq -r ".osds[] | select(.osd == ${osd_id}) | .in")" = "x1" ] ; then
            log_info "Ceph OSD ${osd_id} is back in, disk ${dev} is not removed"
            return 1
        fi
        if ! ceph_osd_is_osd_purged "$osd_id" ; then
            are_osds_purged="false"
        fi
    done

    ((nth_attempt++))
    if [ $nth_attempt -gt $limit ] ; then
        log_info "disk ${dev} is not cleaned up"
        return 1
    fi

    if [[ "$are_osds_purged" != "true" ]] ; then
        # retry
        $HEX_SDK util_cron_add_every_minute_job \
            "$HEX_SDK ceph_osd_remove_disk_cleanup \"$dev\" \"$nth_attempt\"" \
            "$HEX_SDK ceph_osd_remove_disk_cleanup \"$dev\" "

        # log it
        log_info "set to try remove disk cleanup for ${dev} with attempt ${nth_attempt}"
        return 1
    fi

    # clean up the OSDs in case some testing created those in phantom status
    for osd_id in $osd_ids ; do
        Quiet -n $CEPH osd purge "$osd_id" --yes-i-really-mean-it
    done

    # perform the cleanup
    Quiet ceph_osd_zap_disk $dev
    Quiet ceph_osd_create_map
    Quiet ceph_adjust_cache_flush_bytes
}

ceph_osd_remove_disk()
{
    # remove existing OSDs on a disk
    # !!!USE WITH CAUTIONS!!!

    local dev=$1
    local mode=${2:-safe}
    [ -n "$(readlink -e $dev)" ] || Error "no such device $dev"
    ceph_osd_list_disk 2>/dev/null | grep -q $dev || Error "no such OSD disk $dev"
    [[ "$($CEPH -s -f json | jq -r .health.status)" == "HEALTH_OK" || "$mode" != "safe" ]] || Error "ceph health has to be OK to proceed disk removals"

    local osd_ids="$(ceph_osd_get_ids "$dev")"
    local osd_id=""
    if [[ "$mode" == "force" ]] ; then
        ceph_osd_force_remove $osd_ids 2>/dev/null || Error "Ceph OSDs $osd_ids not removed, $dev not wiped"
        osd_ids=""
    elif [[ "$mode" == "force_lost" ]] ; then
        ceph_osd_force_remove --lost $osd_ids 2>/dev/null || Error "Ceph OSDs $osd_ids not removed, $dev not wiped"
        osd_ids=""
    elif [[ "$mode" == "safe" ]] ; then
        # drain the disk's OSDs together; they are purged or restored together
        local weights=""
        for osd_id in $osd_ids ; do
            $CEPH osd df "osd.${osd_id}"
            timeout 600 ceph tell "osd.${osd_id}" compact >/dev/null 2>&1 || true
            weights="$weights $(ceph_osd_drain $osd_id 2>/dev/null)"
        done
        [ -z "$osd_ids" ] || ceph_osd_safe_remove "$(echo $osd_ids)" "$(echo $weights)" "1" "" "0" "$dev"
        ceph_osd_remove_disk_cleanup "$dev" "1"
        return 0
    fi
    for osd_id in $osd_ids ; do
        ceph_osd_remove $osd_id $mode 2>/dev/null
        # For raw osd disk, modify PARTLABEL to exclude disk in next hex_config refresh_ceph_osd
        # Quiet parted $dev name $i removed
    done

    # perform the cleanup
    Quiet ceph_osd_zap_disk $dev
    Quiet ceph_osd_create_map
    Quiet ceph_adjust_cache_flush_bytes
    return 0
}

# The pools that would be left with fewer failure domains than copies if the OSDs of node $1
# went away: their PGs would stay undersized for good, and no cleanup after the removal can
# fix that, only another node or a new pool layout can (cubecos#2423). A pool needs `size`
# failure domains, which is k+m for an erasure-coded one; a failure domain counts while it
# holds an OSD that is in and has CRUSH weight, under the root the pool's rule takes, device
# class shadow roots included. The node's own OSDs count whether they are in or not: it is down
# by now, and the monitors mark a down OSD out after 20 s. A pool none of the node's OSDs can
# serve is not affected. Prints one line per short pool and fails when there is any.
ceph_host_remove_precheck()
{
    local host=$1 tree rules pools osds
    tree=$($CEPH osd crush tree --show-shadow -f json 2>/dev/null) || return 1
    rules=$($CEPH osd crush rule dump -f json 2>/dev/null) || return 1
    pools=$($CEPH osd pool ls detail -f json 2>/dev/null) || return 1
    osds=$($CEPH osd dump -f json 2>/dev/null) || return 1
    HOST="$host" TREE="$tree" RULES="$rules" POOLS="$pools" OSDS="$osds" python3 -c '
import json, os, sys
host = os.environ["HOST"]
nodes = {n["id"]: n for n in json.loads(os.environ["TREE"])["nodes"]}
rules = {r["rule_id"]: r for r in json.loads(os.environ["RULES"])}
live = {o["osd"] for o in json.loads(os.environ["OSDS"])["osds"] if o["in"] == 1}
def osds(i):
    n = nodes.get(i)
    if n is None: return set()
    if n["type"] == "osd": return {i} if i in live and n.get("crush_weight", 0) > 0 else set()
    return set().union(*[osds(c) for c in n.get("children", [])])
def domains(i, fd):
    n = nodes.get(i)
    if n is None: return []
    if n["type"] == fd: return [i]
    return sum([domains(c, fd) for c in n.get("children", [])], [])
# the node is down, so the monitors have marked its OSDs out after 20 s; count them as they were
leaving = {c for i, n in nodes.items()
           if n["type"] == "host" and n["name"].split("~")[0] == host
           for c in n.get("children", []) if c in nodes and nodes[c]["type"] == "osd"}
live |= leaving
short = 0
for p in json.loads(os.environ["POOLS"]):
    steps = rules[p["crush_rule"]]["steps"]
    take = next(s["item"] for s in steps if s["op"] == "take")
    fd = next((s["type"] for s in steps if s["op"].startswith("chooseleaf")),
              ([s["type"] for s in steps if s["op"].startswith("choose")] or ["osd"])[-1])
    sets = [osds(d) for d in domains(take, fd)]
    before = sum(1 for s in sets if s)
    after = sum(1 for s in sets if s - leaving)
    if after < before and after < p["size"]:
        print("pool %s needs %d %ss, %d would remain without %s" % (p["pool_name"], p["size"], fd, after, host))
        short = 1
sys.exit(short)
'
}

# True when every OSD of $@ is down, has no PG mapped and no PG waits on it for its latest copy:
# what ceph_osd_safe_remove purges on "no reported stats". A long-down OSD reports none, and
# safe-to-destroy cannot judge it while any PG of the cluster is not active+clean, even one in an
# unrelated pool.
_ceph_osds_down_and_empty()
{
    local id up pgs
    for id in "$@" ; do
        up=$($CEPH osd dump -f json | jq -r ".osds[] | select(.osd == $id) | .up")
        pgs=$($CEPH osd df osd.$id -f json | jq -r ".nodes[] | select(.id == $id) | .pgs")
        [ "x$up" = x0 ] && [ "x${pgs:-0}" = x0 ] && [ -z "$(ceph_osd_pgs_waiting_on $id)" ] || return 1
    done
}

# Remove the OSDs and the CRUSH bucket of node $1, which has been shut down for good (cluster
# remove_node). Nothing can run on the node any more, so the OSDs are taken out, their data is
# recovered from the other copies, and they are purged only once safe-to-destroy says that no
# PG needs them, or once they are down with no PG mapped and none waiting on them, waiting at
# most $2 seconds (default 3600). A timeout leaves them out and fails, and the removal can be
# run again once the recovery is done.
ceph_osd_host_remove()
{
    local host=$1 timeout=${2:-3600}
    local tree ids id waited=0

    tree=$($CEPH osd tree -f json) || return 1
    echo "$tree" | jq -e --arg h "$host" '.nodes[] | select(.type == "host" and .name == $h)' >/dev/null || return 0
    ids=$($CEPH osd ls-tree $host) || return 1
    ids=$(echo $ids)

    if [ -n "$ids" ] ; then
        $CEPH osd out $ids || return 1
        until $CEPH osd safe-to-destroy $ids >/dev/null 2>&1 || _ceph_osds_down_and_empty $ids ; do
            if [ $waited -ge $timeout ] ; then
                echo "ceph has not recovered the data of OSDs $ids after ${timeout}s, they stay out: $($CEPH osd safe-to-destroy $ids 2>&1 | tail -1)" >&2
                return 1
            fi
            [ $((waited % 300)) -ne 0 ] || echo "waiting for ceph to recover the data of OSDs $ids: $($CEPH pg stat 2>/dev/null)"
            sleep 30
            waited=$((waited + 30))
        done
        for id in $ids ; do
            $CEPH osd purge $id --yes-i-really-mean-it || return 1
        done
    fi

    $CEPH osd crush rm $host || return 1
    echo "removed $host${ids:+ and OSDs $ids} from ceph"
}

# Keep LVM to the DAS disks and their partitions, the only devices this node's
# PVs are on. use_devicesfile is on, but without its devices file
# (LVM_DEVICES_FILE) LVM reads every block device, so each lvs ceph-volume runs,
# and the scans below, opened every FC and mpath LUN, where a read can block for
# good (cubecos#2165). LVM adds the PVs it creates itself; this only ever adds,
# since a PV missing from the file leaves its OSD down.
ceph_lvm_devices_sync()
{
    local devs="" d pvs pv
    for d in $($HEX_SDK storage_list_das_disks) ; do
        devs+=" $(lsblk -pnlo NAME,TYPE "$d" 2>/dev/null | awk '$2 == "disk" || $2 == "part" { print $1 }')"
    done
    devs=$(echo $devs)
    if [ -n "$devs" ] ; then
        pvs=$(_ceph_probe pvs --noheadings -o pv_name --devices ${devs// /,})
        [ $? -ne 124 ] || return 1
        for pv in $pvs ; do
            _ceph_probe lvmdevices -y --adddev "$pv" >/dev/null
        done
    fi
    # with no PV at all, an empty file still keeps LVM off every other device
    [ -e $LVM_DEVICES_FILE ] || : > $LVM_DEVICES_FILE
}

ceph_osd_activate_lvms()
{
    ceph_lvm_devices_sync
    _hex_function_ret /usr/sbin/pvscan
    _hex_function_ret /usr/sbin/vgscan
    _hex_function_ret /usr/sbin/vgchange -ay
    _hex_function_ret /usr/sbin/ceph-volume lvm activate --all "$@"
}

# ids of this node's LVM OSDs, encrypted ones included, space separated
ceph_osd_list_lvm_ids()
{
    ceph-volume lvm list --format json 2>/dev/null | jq -r 'keys[]' | sort -n | tr '\n' ' ' | sed 's/ $//'
}

# osd_memory_target of each local OSD: a fifth of host RAM split across the local
# OSDs, clamped to [2G, 4G] on rotational and [4G, 4G] on flash devices.
# Prints "<id> <hdd|ssd> <bytes>" per OSD; nothing when no OSD is mounted.
ceph_osd_memory_targets()
{
    local osdpth=${CEPH_OSD_DIR:-/var/lib/ceph/osd}
    local gib=1073741824
    local -a ids=() rotas=()
    local d
    for d in $osdpth/ceph-* ; do
        [ -e "$d/block" ] || continue
        ids+=("${d##*-}")
        rotas+=("$(lsblk -dno ROTA "$(readlink -f "$d/block")" 2>/dev/null | tr -d ' ')")
    done
    [ ${#ids[@]} -gt 0 ] || return 0

    local mem_total=$(awk '/^MemTotal:/ {print $2 * 1024; exit}' ${PROC_MEMINFO:-/proc/meminfo})
    local share=$(( ${mem_total:-0} / 5 / ${#ids[@]} ))
    local i cls floor target
    for i in "${!ids[@]}" ; do
        if [ "${rotas[$i]}" = "0" ] ; then
            cls=ssd ; floor=$(( 4 * gib ))
        else
            cls=hdd ; floor=$(( 2 * gib ))
        fi
        target=$share
        [ $target -ge $floor ] || target=$floor
        [ $target -le $(( 4 * gib )) ] || target=$(( 4 * gib ))
        echo "${ids[$i]} $cls $target"
    done
}

# Write ceph_osd_memory_targets into the mon config db; a no-op without quorum.
ceph_osd_memory_target_apply()
{
    $CEPH -s >/dev/null 2>&1 || return 0

    local id cls target rc=0
    while read -r id cls target ; do
        [ -n "$id" ] || continue
        [ "$($CEPH config get osd.$id osd_memory_target 2>/dev/null)" != "$target" ] || continue
        if ! $CEPH config set osd.$id osd_memory_target $target ; then
            log_warning "ceph_osd_memory_target_apply: failed to set osd.$id osd_memory_target to $target"
            rc=1
        fi
    done <<< "$(ceph_osd_memory_targets)"
    return $rc
}

ceph_osd_get_cache_size()
{
    local cachepool=${1:-$BUILTIN_CACHEPOOL}
    local rf=$($CEPH osd pool get $cachepool size | awk '{print $2}')
    local result=0
    # add each size into result (e.g.: 8.31,TiB 865,GiB)
    # 'osd df <pool>' already lists exactly the OSDs the pool's CRUSH rule can
    # select, so the device class must not be filtered again here: a cache on
    # nvme -- or on any other class -- would otherwise sum to zero. $1 is the
    # OSD id, which keeps the header, TOTAL and MIN/MAX rows out.
    for sz in $($CEPH osd df $cachepool | awk '$1 ~ /^[0-9]+$/ {print $5","$6}') ; do
        local N=$(echo $sz | awk -F',' '{print $1}')
        local U=$(echo $sz | awk -F',' '{print $2}')
        case "$U" in
            "PiB") result=$(bc <<< "$result+$N*1024*1024*1024*1024*1024") ;;
            "TiB") result=$(bc <<< "$result+$N*1024*1024*1024*1024") ;;
            "GiB") result=$(bc <<< "$result+$N*1024*1024*1024") ;;
            "MiB") result=$(bc <<< "$result+$N*1024*1024") ;;
            "KiB") result=$(bc <<< "$result+$N*1024") ;;
            ?) return 2
        esac
    done
    # cut-off 10% just in case ceph over-report the size
    result=$(bc <<< "$result/$rf*0.9")
    result=$(echo $result | grep -oe '^[0-9]\+')
    # returned result has to be prorated by configured burst rate
    local CACHE_FULL_RATIO=$($CEPH osd pool get $cachepool cache_target_full_ratio -f json 2>/dev/null | jq -r .cache_target_full_ratio)
    result=$(bc <<< "$result * ${CACHE_FULL_RATIO:-1} / 1")

    echo -n $result
}

# check if cache of backPool is on or off
# $1 - backPool name (e.g.: $BUILTIN_BACKPOOL)
ceph_osd_test_cache()
{
    local cachepool=$(ceph_get_cache_by_backpool $1)

    if [ -z "$cachepool" ] ; then
        echo "No cache associated with backpool: $1" && return 1
    else
        $CEPH osd pool get $cachepool hit_set_type &>/dev/null && echo -n "on" || echo -n "off"
    fi
}

# params:
# $1 - disk name (e.g.: /dev/sdb)
# $2 - rule name (e.g.: ssd)
# $3 - cache pool name (e.g.: $BUILTIN_CACHEPOOL or userdef-cache)
ceph_osd_promote_disk()
{
    local dev=$1
    local rule=${2:-ssd}
    local cachepool=${3:-$BUILTIN_CACHEPOOL}
    # check
    [ -n "$dev" ] || return 1
    [ "x$(ceph_osd_get_class $dev)" != "x$rule" ] || return 0
    [ "$($CEPH -s -f json | jq -r .health.status)" = "HEALTH_OK" ] || Error "ceph health has to be OK to proceed disk promotion"
    [ "x$($CEPH -s -f json | jq -r .pgmap.recovering_objects_per_sec)" = "xnull" ] || Error "cannot promote disk while ceph is recovering"
    local osd_list=$(for i in $($HEX_SDK ceph_get_ids_by_dev $dev) ; do echo osd.$i ; done)
    # The OSDs are deliberately NOT marked out first. That used to happen here,
    # on the theory that emptying them made the movement one remapping rather
    # than two. It does the opposite: `osd out` reweights an OSD to zero for
    # every pool on it, so every one of them drains and then refills, while the
    # class change alone moves only the pools whose rule is scoped to a class.
    # Computed with crushtool against a three-node cluster's own map, 128 PGs
    # per rule, promoting one disk from hdd to ssd:
    #
    #   rule                                    leaving it in   marking it out
    #   replicated_rule (no cache tier)                     0   31 + 0 + 31 = 62
    #   rule-hdd (what `cache switch on` pins to)          80   58 + 46 + 0 = 104
    #   rule-ssd (the cachepool)                           71   0 + 55 + 48 = 103
    #
    # The last row settles it: `osd out` is free there (the disk is still hdd,
    # so a rule selecting ssd never picked it), the class change costs 55, and
    # `osd in` costs another 48 -- the pair splits into two the one remapping
    # the comment it replaced claimed to be preventing. #1488, and #1464 for
    # the same fix in ceph_device_tier_update.
    # move osd to $rule
    Quiet -n $CEPH osd crush rm-device-class $osd_list
    Quiet -n $CEPH osd crush set-device-class $rule $osd_list

    local settled=1
    for i in {1..60} ; do
        sleep 10
        recovering=$($CEPH -s -f json | jq -r .pgmap.recovering_objects_per_sec)
        if [ "x$recovering" = "xnull" ] ; then
            sleep 5
            recovering_CONFIRM=$($CEPH -s -f json | jq -r .pgmap.recovering_objects_per_sec)
            if [ "x$recovering_CONFIRM" = "xnull" ] ; then
                settled=0
                break
            fi
        else
            echo "recovering $recovering obj/sec"
        fi
    done

    Quiet -n ceph_adjust_cache_flush_bytes
    if [ $settled -ne 0 ] ; then
        # Not a failure of the class change -- that is already made. But the
        # caller asked for a settled cluster and is not getting one, and the
        # function used to return 0 here, so nothing downstream could tell.
        echo "Warning: still recovering after 600s; the class change is done and" >&2
        echo "         data movement continues in the background" >&2
        return 1
    fi
    return 0
}

# params:
# $1 - disk name (e.g.: /dev/sdb)
# $2 - rule name (e.g.: hdd)
ceph_osd_demote_disk()
{
    local dev=$1
    local rule=${2:-hdd}
    # check
    [ -n "$dev" ] || return 1
    [ "x$(ceph_osd_get_class $dev)" != "x$rule" ] || return 0
    [ "$($CEPH -s -f json | jq -r .health.status)" = "HEALTH_OK" ] || Error "ceph health has to be OK to proceed disk demotion"
    [ "x$($CEPH -s -f json | jq -r .pgmap.recovering_objects_per_sec)" = "xnull" ] || Error "cannot demote disk while ceph is recovering"
    local osd_list=$(for i in $($HEX_SDK ceph_get_ids_by_dev $dev) ; do echo osd.$i ; done)
    local old_rule=$(ceph_osd_get_class $dev)
    local nums=$($CEPH osd crush class ls-osd $old_rule | wc -l)
    # MUST leave at least 1 disk in cache
    if [ "$(ceph_osd_test_cache)" == "on" ] ; then
        [ $nums -gt 2 ] || return 1
    fi
    # Not marked out first, for the reasons measured in ceph_osd_promote_disk
    # above -- this is the same transition in the opposite direction (#1488).
    # move osd to new $rule
    Quiet -n $CEPH osd crush rm-device-class $osd_list
    Quiet -n $CEPH osd crush set-device-class $rule $osd_list

    local settled=1
    for i in {1..60} ; do
        sleep 10
        recovering=$($CEPH -s -f json | jq -r .pgmap.recovering_objects_per_sec)
        if [ "x$recovering" = "xnull" ] ; then
            sleep 5
            recovering_CONFIRM=$($CEPH -s -f json | jq -r .pgmap.recovering_objects_per_sec)
            if [ "x$recovering_CONFIRM" = "xnull" ] ; then
                settled=0
                break
            fi
        else
            echo "recovering $recovering obj/sec"
        fi
    done

    Quiet -n ceph_adjust_cache_flush_bytes
    if [ $settled -ne 0 ] ; then
        # Not a failure of the class change -- that is already made. But the
        # caller asked for a settled cluster and is not getting one, and the
        # function used to return 0 here, so nothing downstream could tell.
        echo "Warning: still recovering after 600s; the class change is done and" >&2
        echo "         data movement continues in the background" >&2
        return 1
    fi
    return 0
}

# params:
# $1 - backPool
# $2 - mode
ceph_osd_set_cache_mode()
{
    local cachepool=$(ceph_get_cache_by_backpool $1)
    if [ -z "$cachepool" ] ; then
        echo "Error: no cache associated with backpool: $1"
        ceph_backpool_cache_list
        return 1
    fi
    local mode=$2

    if [ $# -lt 2 ] ; then
        echo "Usage: $0 backPool Mode" && return 1
    fi

    if [ "$cachepool" = "$BUILTIN_CACHEPOOL" ] || ($CEPH osd pool ls | grep "[-]cache" | grep -q $cachepool) ; then
        Quiet -n $CEPH osd tier cache-mode $cachepool $mode --yes-i-really-mean-it
    else
        echo "$cachepool is not a recognized cache pool" && return 1
    fi
}

# $1 - backPool name (e.g.: $BUILTIN_BACKPOOL)
ceph_osd_cache_flush()
{
    local cachepool=$(ceph_get_cache_by_backpool $1)
    if [ -z "$cachepool" ] ; then
        echo "Error: no cache associated with backpool: $1"
        Quiet -n ceph_backpool_cache_list
        return 1
    fi

    rados -p $cachepool cache-try-flush-evict-all
}

# $1 - backPool name (e.g.: $BUILTIN_BACKPOOL)
ceph_osd_cache_profile_get()
{
    local cachepool=$(ceph_get_cache_by_backpool $1)
    if [ -z "$cachepool" ] ; then
        echo "Error: no cache associated with backpool: $1"
        Quiet -n ceph_backpool_cache_list
        return 1
    fi

    local ratio=$($CEPH osd pool get $cachepool cache_target_full_ratio -f json 2>/dev/null | jq .cache_target_full_ratio_micro)
    if [ "$ratio" = "300000" ] ; then
        echo 'high-burst'
    elif [ "$ratio" = "600000" ] ; then
        echo 'default'
    elif [ "$ratio" = "800000" ] ; then
        echo 'low-burst'
    else
        echo "disabled"
    fi
}

# $1 - backPool name (e.g.: $BUILTIN_BACKPOOL)
# $2 - [<1|2|3>]
#      1: high-burst (70% burst, 30% cache)
#      2: default (40% burst, 60% cache)
#      3: low-burst (20% burst, 80% cache)
ceph_osd_cache_profile_set()
{
    local cachepool=$(ceph_get_cache_by_backpool $1)
    if [ -z "$cachepool" ] ; then
        echo "Error: no cache associated with backpool: $1"
        ceph_backpool_cache_list
        return 1
    fi
    local profile=$2

    if [ "$profile" = "high-burst" ] ; then
        Quiet -n $CEPH osd pool set $cachepool cache_target_dirty_ratio .1
        Quiet -n $CEPH osd pool set $cachepool cache_target_dirty_high_ratio .2
        Quiet -n $CEPH osd pool set $cachepool cache_target_full_ratio .3
    elif [ "$profile" = "default" ] ; then
        Quiet -n $CEPH osd pool set $cachepool cache_target_dirty_ratio .2
        Quiet -n $CEPH osd pool set $cachepool cache_target_dirty_high_ratio .4
        Quiet -n $CEPH osd pool set $cachepool cache_target_full_ratio .6
    elif [ "$profile" = "low-burst" ] ; then
        Quiet -n $CEPH osd pool set $cachepool cache_target_dirty_ratio .4
        Quiet -n $CEPH osd pool set $cachepool cache_target_dirty_high_ratio .6
        Quiet -n $CEPH osd pool set $cachepool cache_target_full_ratio .8
    else
        echo "Error: $profile is not one of the valid settings, high-burst, default or low-burst"
    fi
    Quiet -n ceph_adjust_cache_flush_bytes
}

# $1 - pool name (e.g.: $BUILTIN_BACKPOOL)
ceph_osd_enable_cache()
{
    local backpool=${1:-$BUILTIN_BACKPOOL}
    local cachepool=$(ceph_get_cache_by_backpool $backpool)
    if [ -z "$cachepool" ] ; then
        echo "Error: no cache associated with backpool: $1"
        Quiet -n ceph_backpool_cache_list
        return 1
    fi

    # associate backdev, ceph osd tier add {cold} {hot}
    if ! $CEPH osd tier add $backpool $cachepool ; then
        # failed to add tier pool, recreate it
        Quiet ceph_recreate_cache_pool $backpool || return 1
        Quiet -n $CEPH osd tier add $backpool $cachepool
    fi
    Quiet -n $CEPH osd tier set-overlay $backpool $cachepool
    # set cache mode, ceph osd tier cache-mode ${hot} ${mode}
    Quiet -n $CEPH osd tier cache-mode $cachepool readproxy
    Quiet -n $CEPH osd pool set $cachepool hit_set_type bloom
    Quiet -n $CEPH osd pool set $cachepool hit_set_period 28800
    # set cache size

    Quiet -n $CEPH osd pool set $cachepool cache_min_flush_age 600
    Quiet -n $CEPH osd pool set $cachepool cache_min_evict_age 43200
    Quiet -n ceph_osd_cache_profile_set $backpool default
    Quiet -n ceph_adjust_cache_flush_bytes
}

ceph_osd_disable_cache()
{
    local backpool=${1:-$BUILTIN_BACKPOOL}
    local cachepool=$(ceph_get_cache_by_backpool $backpool)
    if [ -z "$cachepool" ] ; then
        echo "Error: no cache associated with backpool: $1"
        Quiet -n ceph_backpool_cache_list
        return 1
    fi

    if echo "$backpool" | grep -q "[-]pool$" ; then
        local bucket=${backpool%-pool}
        local rule=$bucket
        local rule_ssd=${bucket}-ssd
        local rule_hdd=${bucket}-hdd
    else
        if [ "$cachepool" = "$BUILTIN_CACHEPOOL" ] ; then
            local fsmetapool="cephfs_metadata"
        fi
        local bucket=default
        local rule=replicated_rule
        local rule_ssd=rule-ssd
        local rule_hdd=rule-hdd
    fi

    $CEPH osd pool ls | grep -q "^${backpool}$" || exit 1
    $CEPH osd pool ls | grep -q "^${cachepool}$" || exit 1
    [ "x$(ceph_osd_test_cache $backpool)" = "xon" ] || exit 1

    # The sweep at the bottom of the $BUILTIN_BACKPOOL branch resets crush_rule
    # on every pool it does not recognize, and a device tier pool is named by its
    # operator, so it matches none of the suffixes in that skip list. Every name
    # ceph_device_tier_names prints is left alone: the registry entries, and any
    # pool with a device class and a CRUSH rule of its own name. The registry is
    # each control's own settings.txt and can miss a tier another control made,
    # so the registry alone would make the answer depend on which node ran the
    # switch (#2080); the Ceph side is the same from everywhere. Read it here,
    # before the first mutation: once the overlay is off there is no way to stop
    # half way, so "cannot read it" has to fail while failing is still free. The
    # other branches do not sweep and do not need it.
    local devtiers=
    if [ "$backpool" = "$BUILTIN_BACKPOOL" ] ; then
        if ! devtiers=$(ceph_device_tier_names) ; then
            echo "Error: cannot read the device tiers (the registry in $SETTINGS_TXT, or Ceph's device classes, CRUSH rules and pools); nothing was changed"
            return 1
        fi
        devtiers=$(printf '%s\n' "$devtiers" | cut -d'|' -f2-)
    fi

    # set to forward so no more dirty objects
    rados -p $cachepool cache-flush-evict-all &>/dev/null || true
    Quiet -n $CEPH osd tier cache-mode $cachepool none --yes-i-really-mean-it
    # flush cache
    # It's ok to have dirty objects when cache-mode is readproxy, which
    # makes possible no downtime while switching on/off cache
    rados -p $cachepool cache-flush-evict-all &>/dev/null || true
    # de-couple hot/cold devices
    Quiet -n $CEPH osd tier remove-overlay $backpool
    Quiet -n $CEPH osd tier remove $backpool $cachepool

    if [ "$backpool" = "$BUILTIN_BACKPOOL" ] ; then
        for p in $($CEPH osd pool ls) ; do
            if _ceph_device_tier_is_registered "$p" "$devtiers" ; then
                continue
            fi
            case $p in
                *-pool|*-cache|*-ssd)
                    continue
                    ;;
                *)
                    if ! $CEPH osd pool get $p erasure_code_profile >/dev/null 2>&1 ; then
                        if [ "x$(ceph_osd_test_cache $p)" != "xon" ] ; then
                            $CEPH osd pool get $p crush_rule | grep -q replicated_rule || $CEPH osd pool set $p crush_rule $rule
                        fi
                    fi
                    ;;
            esac
        done
    elif echo "$backpool" | grep -q "[-]pool$" ; then
        Quiet -n $CEPH osd pool set $backpool crush_rule $rule
        Quiet -n $CEPH osd pool set $cachepool crush_rule $rule
    else
        if [ "x$(ceph_osd_test_cache $BUILTIN_BACKPOOL)" = "xon" ] ; then
            Quiet -n $CEPH osd pool set $backpool crush_rule $rule_hdd
        else
            Quiet -n $CEPH osd pool set $backpool crush_rule $rule
        fi
        Quiet -n $CEPH osd pool set $cachepool crush_rule $rule
    fi
    # Don't remove rule-ssd because it could be used by cinder-volumes-ssd pool
    # Don't remove rule-hdd because it could be used by other cache pools
}

# $1 - pool name (e.g.: $BUILTIN_BACKPOOL)
ceph_osd_create_cache()
{
    local backpool=${1:-$BUILTIN_BACKPOOL}
    local cachepool=$(ceph_get_cache_by_backpool $1)
    if [ -z "$cachepool" ] ; then
        echo "Error: no cache associated with backpool: $1"
        Quiet -n ceph_backpool_cache_list
        return 1
    fi

    if echo "$backpool" | grep -q "[-]pool$" ; then
        local bucket=${backpool%-pool}
        local rule=$bucket
        local rule_ssd=${bucket}-ssd
        local rule_hdd=${bucket}-hdd
    else
        if [ "$cachepool" = "$BUILTIN_CACHEPOOL" ] ; then
            local fsmetapool="cephfs_metadata"
        fi
        local bucket=default
        local rule=replicated_rule
        local rule_ssd=rule-ssd
        local rule_hdd=rule-hdd
    fi

    # Paired with the read in ceph_osd_disable_cache -- the sweep below is the
    # other half of the same rewrite, and guarding only one of them leaves the
    # damage one-directional instead of absent. Same set of names, for the same
    # reason (#2080), and the same reason for reading it up front: enable_cache
    # is the first mutation and there is no way back over it.
    local devtiers=
    if [ "$backpool" = "$BUILTIN_BACKPOOL" ] ; then
        if ! devtiers=$(ceph_device_tier_names) ; then
            echo "Error: cannot read the device tiers (the registry in $SETTINGS_TXT, or Ceph's device classes, CRUSH rules and pools); nothing was changed"
            return 1
        fi
        devtiers=$(printf '%s\n' "$devtiers" | cut -d'|' -f2-)
    fi

    Quiet ceph_osd_enable_cache $backpool || return 1

    if ! ($CEPH osd crush rule list | grep -q $rule_ssd) ; then
        # create $rule
        Quiet -n $CEPH osd crush rule create-replicated $rule_ssd $bucket host ssd
    fi
    if ! ($CEPH osd crush rule list | grep -q $rule_hdd) ; then
        # create $rule
        Quiet -n $CEPH osd crush rule create-replicated $rule_hdd $bucket host hdd
    fi
    if ! ($CEPH osd pool get $cachepool crush_rule | grep -q $rule_ssd) ; then
        # set ${hot} rule for cache tier
        Quiet -n $CEPH osd pool set $cachepool crush_rule $rule_ssd
    fi
    if [ "$backpool" = "$BUILTIN_BACKPOOL" ] ; then
        if ! ($CEPH osd pool get $fsmetapool crush_rule | grep -q $rule_ssd) ; then
            # set ${hot} rule for cache tier
            Quiet -n $CEPH osd pool set $fsmetapool crush_rule $rule_ssd
        fi
        for p in $($CEPH osd pool ls) ; do
            if _ceph_device_tier_is_registered "$p" "$devtiers" ; then
                continue
            fi
            case $p in
                $BUILTIN_CACHEPOOL|cephfs_metadata)
                    continue
                    ;;
                *-pool|*-cache|*-ssd)
                    continue
                    ;;
                *)
                    if ! $CEPH osd pool get $p erasure_code_profile >/dev/null 2>&1 ; then
                        if ! ($CEPH osd pool get $p crush_rule | grep -q $rule_hdd) ; then
                            Quiet -n $CEPH osd pool set $p crush_rule $rule_hdd
                        fi
                    fi
                    ;;
            esac
        done
    else
        Quiet -n $CEPH osd pool set $backpool crush_rule $rule_hdd
    fi
}

# $1 - pool name
# Prints how many objects in the pool carry the dirty flag, i.e. were written
# into it as a cache tier and never flushed to the base pool. Summed from the
# PG stats rather than read from `ceph df detail`, which prints dirty as 0 for
# any pool that is not a tier right now -- the very state a cache pool is in
# once switch-off has detached it.
_ceph_pool_dirty_objects()
{
    local n
    n=$($CEPH pg ls-by-pool $1 -f json 2>/dev/null | jq -e '[.pg_stats[].stat_sum.num_objects_dirty] | add // 0' 2>/dev/null) || return 1
    [[ "$n" =~ ^[0-9]+$ ]] || return 1
    echo $n
}

# $1 - backpool name (e.g.: $BUILTIN_BACKPOOL)
ceph_recreate_cache_pool()
{
    local backpool=${1:-$BUILTIN_BACKPOOL}
    local cachepool=$(ceph_get_cache_by_backpool $backpool)
    if [ -z "$cachepool" ] ; then
        echo "Error: no cache associated with backpool: $backpool"
        Quiet -n ceph_backpool_cache_list
        return 1
    fi
    local size=$($CEPH osd pool get $cachepool size | awk '{print $2}' | tr -d '\n')
    if ! [[ "$size" =~ ^[1-9][0-9]*$ ]] ; then
        echo "Error: cannot read the replica size of $cachepool, not recreating it"
        return 1
    fi

    # A cache pool left non-empty by switch-off is the normal case: objects a
    # client still watches flush but cannot be evicted, and those are stale
    # copies of what the base pool holds, so deleting them is right. A dirty
    # object is different -- it was never flushed and this pool holds the only
    # copy (#1436). Refuse rather than delete, and fail closed if it cannot be read.
    local dirty
    if ! dirty=$(_ceph_pool_dirty_objects $cachepool) ; then
        echo "Error: cannot read the dirty object count of $cachepool, not deleting it"
        return 1
    fi
    if [ "$dirty" != "0" ] ; then
        echo "Error: $cachepool holds $dirty dirty object(s) never flushed to $backpool, not deleting it"
        return 1
    fi

    Quiet $CEPH osd pool delete $cachepool $cachepool --yes-i-really-really-mean-it || return 1
    Quiet -n ceph_create_pool $cachepool rbd
    Quiet -n ceph_adjust_pool_size "$cachepool" $size
    local pgs=$($CEPH osd pool get $backpool pg_num -f json | jq -r .pg_num)
    Quiet -n $CEPH osd pool set $cachepool pg_num $pgs  --yes-i-really-mean-it
    Quiet -n $CEPH osd pool set $cachepool pgp_num $pgs
}

# VIP of the peer site, from /etc/ceph/<ctlr>-<vip>-site.conf (ctlr may contain '-')
ceph_mirror_peer_vip()
{
    local dir=${1:-/etc/ceph}
    find $dir/ -type f -name "*-site.conf" | sed -e "s;.*/;;" -e "s/-site[.]conf$//" | grep -oE "([0-9]{1,3}[.]){3}[0-9]{1,3}$"
}

# A normal promote demotes the peer first. Refuse when it is unknown or unreachable
# rather than fall back to --force, which leaves both sites primary.
# $1: peer vip
ceph_mirror_peer_check()
{
    local peer_vip=$1
    local sshcmd="ssh -o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no"

    if [ -z "$peer_vip" ] ; then
        echo "Error: no paired site found (/etc/ceph/*-site.conf missing), not promoting. Pair the sites again, or use a force promote if the peer site is down" >&2
        return 1
    fi
    if ! timeout 3 $sshcmd root@$peer_vip "exit 0" 2>/dev/null ; then
        echo "Error: remote site $peer_vip unreachable, not promoting: a normal promote has to demote it first. Use a force promote if that site is down" >&2
        return 1
    fi
}

# $1: site name
# reset-failed so frequent restarts don't hit StartLimitBurst
ceph_mirror_daemon_restart()
{
    local unit=ceph-rbd-mirror@${1}.service
    cmd -c systemctl reset-failed $unit
    cmd -c systemctl restart $unit
}

# $1: pool name
# $2: peer name
ceph_mirror_pool_peer_set()
{
    local pool=$1
    local peer=$2

    if ! rbd mirror pool info $pool --format json | jq -r .peers[].site_name 2>/dev/null | grep -q $peer ; then
        Quiet -n rbd mirror pool peer add $pool $peer
    fi
}

# params:
# $1: mirror mode
# $2: image id(s)
ceph_mirror_image_enable()
{
    local mode=journal
    local interval=15m
    if [ "$1" = "snapshot" -o "$1" = "journal" ] ; then
        mode=$1
        shift
        if [ "$mode" = "snapshot" ] ; then
            interval=$1
            shift
        fi
    fi

    local vols=$($OPENSTACK volume list --all-projects -f json)
    for i in $* ; do
        local img_id=${i#volume-}
        local img_name=volume-${img_id}
        if rbd info $BUILTIN_BACKPOOL/$img_name >/dev/null 2>&1 ; then
            local img_info=$(rbd info $BUILTIN_BACKPOOL/${img_name} --format json 2>/dev/null)
            local enabled=$(echo $img_info | jq -r '.mirroring.state')
            local sshcmd="ssh -o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no"
            local peer_vip=$(ceph_mirror_peer_vip)


            if [ "$enabled" != "enabled" ] ; then
                local parent_pool=$(echo $img_info | jq -r '.parent.pool')
                local parent_img=$(echo $img_info | jq -r '.parent.image')
                # snapshot mirroring does not copy a clone's copy-up: the peer reads zeros where the
                # primary still reads the parent (https://tracker.ceph.com/issues/61891)
                if [ "$mode" = "snapshot" ] && [ "$parent_img" != "null" ] ; then
                    local flatten_out
                    if ! flatten_out=$(rbd --no-progress flatten $BUILTIN_BACKPOOL/${img_name} 2>&1) ; then
                        printf "%60s failed to flatten, not enabled: %s\n" $BUILTIN_BACKPOOL/${img_name} "$flatten_out"
                        continue
                    fi
                    printf "%60s flattened\n" $BUILTIN_BACKPOOL/${img_name}
                fi
                if [ "$parent_img" != "null" ] ; then
                    local p_info=$(rbd info $parent_pool/$parent_img --format json 2>/dev/null)
                    local p_enabled=$(echo $p_info | jq -r '.mirroring.state')
                    if [ "$p_enabled" != "enabled" ] ; then
                        Quiet -n rbd mirror image enable $parent_pool/$parent_img $mode
                    fi
                fi
                Quiet -n $sshcmd root@$peer_vip "rbd remove $BUILTIN_BACKPOOL/${img_name}"
                if rbd mirror image enable $BUILTIN_BACKPOOL/${img_name} $mode >/dev/null 2>&1 ; then
                    printf "%60s enabled in $mode mode\n" $BUILTIN_BACKPOOL/${img_name}
                    local sync_out
                    if ! sync_out=$($HEX_SDK os_volume_meta_sync $peer_vip NEEDNOPASS $img_id 2>&1) ; then
                        printf "%60s volume record not synced to the peer: %s\n" $BUILTIN_BACKPOOL/${img_name} "$sync_out"
                    fi
                    if [ "$mode" = "snapshot" ] ; then
                        Quiet -n rbd mirror snapshot schedule remove --pool $BUILTIN_BACKPOOL --image $img_name
                        Quiet -n rbd mirror snapshot schedule add --pool $BUILTIN_BACKPOOL --image $img_name $interval
                        Quiet -n $sshcmd root@$peer_vip "rbd mirror snapshot schedule remove --pool $BUILTIN_BACKPOOL --image $img_name"
                        Quiet -n $sshcmd root@$peer_vip "rbd mirror snapshot schedule add --pool $BUILTIN_BACKPOOL --image $img_name $interval"
                    fi

                    local server_id=$(echo $vols | jq -r ".[] | select(.ID == \"${img_id}\").\"Attached to\"[].server_id")
                    if [ "x${server_id}" != "x" ] ; then
                        local server_info=$($OPENSTACK server show ${server_id:-EMPTYSERVERID} --format json)
                        local proj_id=$(echo "$server_info" | jq -r .project_id)
                        local proj=$($OPENSTACK project list -f value | grep "$proj_id " | awk '{print $2}')
                        server_info=$(echo "$server_info" | jq -r | sed "s/\"project_id\": .*/\"project_name\": \"$proj\",/")
                        local mirror_dir=/var/lib/ceph/rbd-mirror
                        local server_file=$mirror_dir/$(echo $server_info | jq -r .name)
                        mkdir -p $mirror_dir ; echo "$server_info" > $server_file
                        Quiet -n cubectl node rsync -r control $server_file
                        echo "$server_info" | $sshcmd root@$peer_vip "mkdir -p $mirror_dir ; cat - > $server_file" 2>/dev/null
                        Quiet -n $sshcmd root@$peer_vip "cubectl node rsync -r control $server_file"
                    fi
                else
                    printf "%60s failed to enable in $mode mode\n" $BUILTIN_BACKPOOL/${img_name}
                fi
            else
                printf "%60s is already enabled\n" $BUILTIN_BACKPOOL/${img_name}
            fi
        else
            printf "%60s does not exist\n" $BUILTIN_BACKPOOL/${img_name} && continue
        fi
    done
}

# params:
# $1: image id
ceph_mirror_image_disable()
{
    local mirror_dir=/var/lib/ceph/rbd-mirror
    for i in $* ; do
        local img_id=${i#volume-}
        local img_name=volume-${img_id}
        local sshcmd="ssh -o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no"

        if rbd info $BUILTIN_BACKPOOL/$img_name >/dev/null 2>&1 ; then
            echo "$BUILTIN_BACKPOOL/${img_name}"
            Quiet -n rbd mirror image disable $BUILTIN_BACKPOOL/$img_name --force
            local peer_vip=$(ceph_mirror_peer_vip)
            Quiet -n $sshcmd root@$peer_vip "$HEX_SDK ceph_mirror_image_meta_remove $img_id"
        else
            printf "%60s does not exist\n" $BUILTIN_BACKPOOL/${img_name} && continue
        fi
    done
}

# $1: image id
ceph_mirror_image_meta_remove()
{
    local img_id=$1
    local vol=$($OPENSTACK volume show $img_id -f json)

    Quiet -n rbd mirror image disable $BUILTIN_BACKPOOL/volume-$img_id --force
    echo $vol | jq -r ".attachments[].server_id" | xargs -i $OPENSTACK server stop {} 2>/dev/null || true
    echo $vol | jq -r ".attachments[].server_id" | xargs -i $OPENSTACK server delete {} 2>/dev/null || true
    Quiet -n $OPENSTACK volume delete $img_id
}

ceph_mirror_avail_volume_list()
{
    if [ "$VERBOSE" == "1" ] ; then
        local FLAG="-v"
    fi

    local vols=$($HEX_SDK $FLAG os_list_volume_by_tenant_basic)
    for img_name in $(rbd mirror pool status $BUILTIN_BACKPOOL --verbose --format json | jq -r .images[].name 2>/dev/null) ; do
        vols=$(echo "$vols" | grep -v ${img_name#volume-})
    done
    [ -z "$vols" ] || echo "$vols"
}

ceph_mirror_added_volume_list()
{
    if [ "$VERBOSE" == "1" ] ; then
        local flag="-v"
    fi

    local vols=$($HEX_SDK $flag os_list_volume_by_tenant_basic)
    for img_name in $(rbd mirror pool status $BUILTIN_BACKPOOL --verbose --format json | jq -r .images[].name 2>/dev/null) ; do
        echo "$vols" | grep "${img_name#volume-}" 2>/dev/null
    done
}

# params:
# $1: pool name
# $2: [promoted|demoted]
ceph_mirror_image_list()
{
    local pool=${1:-$BUILTIN_BACKPOOL}
    local images=
    if [ "$2" = "promoted" ] ; then
        images=$(rbd mirror pool status $pool --verbose --format json | jq -r ".images[] | select(.description == \"local image is primary\").name" 2>/dev/null)
    elif [ "$2" = "demoted" ] ; then
        images=$(rbd mirror pool status $pool --verbose --format json | jq -r ".images[] | select(.description != \"local image is primary\").name" 2>/dev/null)
    else
        images=$(rbd mirror pool status $pool --verbose --format json | jq -r .images[].name 2>/dev/null)
    fi

    for img_name in $images ; do
        if [ "$VERBOSE" == "1" ] ; then
            echo "$img_name"
        else
            echo "${img_name/volume-/}"
        fi
    done
}

ceph_mirror_image_state_sync()
{
    local enabled=$1
    # An empty list means no ceph.mirror.rule.N.volume tunings, as with site pair.
    # storage mirror rule enables images individually without recording rules there;
    # treating this as "mirror nothing" would disable them on each commit and boot.
    [ -n "$enabled" ] || return 0

    for img_name in $(rbd mirror pool status $BUILTIN_BACKPOOL --verbose --format json | jq -r .images[].name 2>/dev/null) ; do
        local img_id=${img_name/volume-/}
        if ! echo "$enabled" | grep -q $img_id ; then
            echo "disable mirrored image $img_name from $BUILTIN_BACKPOOL"
            Quiet -n rbd mirror image disable $BUILTIN_BACKPOOL/${img_name} --force
        fi
    done
}

ceph_mirror_parent_image_remove()
{
    local id=$1
    local pool=${2:-glance-images}

    Quiet -n rbd snap unprotect $pool/${id}@snap
    Quiet -n rbd snap purge $pool/$id
    Quiet -n rbd remove $pool/$id
}

ceph_mirror_disable()
{
    # sequence matters: glance is the parent of cinder
    # disable children pool/images first
    for pool in $BUILTIN_BACKPOOL glance-images ; do
        # remove peers
        for peer_id in $(timeout 5 rbd mirror pool info $pool --format json 2>/dev/null | jq -r .peers[].uuid 2>/dev/null) ; do
            echo "remove peer $peer_id from pool $pool"
            Quiet -n rbd mirror pool peer remove $pool $peer_id
        done

        for img_name in $(timeout 5 rbd mirror pool status $pool --verbose --format json 2>/dev/null | jq -r .images[].name 2>/dev/null) ; do
            echo "disable mirroring $img_name from pool $pool"
            if [ "$pool" = "$BUILTIN_BACKPOOL" ] ; then
                Quiet -n ceph_mirror_image_disable $img_name
            else
                Quiet -n rbd mirror image disable glance-images/$img_name --force
            fi
        done

        Quiet -n timeout 5 rbd mirror pool disable $pool
    done
}

# params:
# $1: site name
ceph_mirror_status()
{
    local self_site=$(find /etc/ceph/ -type l -name *-site.conf | sed  -e "s;.*/;;" -e "s/.conf//")
    local self_status=$(rbd mirror pool status $BUILTIN_BACKPOOL --verbose --cluster $self_site --format json 2>/dev/null)
    local self_health=$(echo $self_status | jq -r .summary.daemon_health)
    self_status=$(echo $self_status | jq -c '.images | sort_by(.name) | unique_by(.name)')
    local border="+----------------------------------------------+----------------------------------------------+"
    local peer_site=$(find /etc/ceph/ -type f -name *-site.conf | sed  -e "s;.*/;;" -e "s/.conf//")
    local peer_status=$(rbd mirror pool status $BUILTIN_BACKPOOL --verbose --cluster $peer_site --format json 2>/dev/null)
    local peer_health=$(echo $peer_status | jq -r .summary.daemon_health)
    peer_status=$(echo $peer_status | jq -c '.images | sort_by(.name) | unique_by(.name)')
    echo "Local time: $(date +'%Y-%m-%d %H:%M:%S')"
    printf "%s\n" $border
    printf "| %44s | %44s |\n" "(local) $self_site $self_health" "(remote) $peer_site $peer_health"

    if [ -z "$self_site" -o -z "$peer_site" ] ; then
        printf "%s\n" $border && return 0
    fi

    local vols=$($OPENSTACK volume list --all-projects -f json)
    local ins=$($OPENSTACK server list --all-projects -f value -c ID -c Name)
    :> /tmp/${self_site}.status
    local img_idx=0
    local img_num=$(echo $self_status | jq 'length')
    img_num=${img_num:-0}
    while [ $img_idx -lt $img_num ] ; do
        local img_name=$(echo $self_status | jq -r --arg idx $img_idx '.[$idx | tonumber].name')
        local vol_id=${img_name#volume-}
        local vol_info=$(rbd info $BUILTIN_BACKPOOL/$img_name --format json)
        local vol_mode=$(echo "$vol_info" | jq -r ".mirroring.mode")
        local img_state=$(echo $self_status | jq -r --arg idx $img_idx '.[$idx | tonumber].state')
        local peer_img_state=$(echo $peer_status | jq -r ".[] | select(.name == \"${img_name}\").state" | sort -u)
        local self_desc=$(echo $self_status | jq -r ".[] | select(.name == \"${img_name}\").description" 2>/dev/null)
        local peer_desc=$(echo $peer_status | jq -r ".[] | select(.name == \"${img_name}\").description" 2>/dev/null)
        local self_sync=$self_desc
        local peer_sync=${peer_desc/local /remote }
        if [ "$(echo $vol_info | jq -r .mirroring.mode)" = "snapshot" ] ; then
            if [  "$self_desc" != "local image is primary" ] ; then
                local next_schedule="$(rbd mirror snapshot schedule status --pool $BUILTIN_BACKPOOL --image $img_name --cluster $self_site --format json 2>/dev/null | jq -r .[].schedule_time)"
                [ -n "$next_schedule" ] || next_schedule="$(rbd mirror snapshot schedule status --pool $BUILTIN_BACKPOOL --image $img_name --cluster $peer_site --format json 2>/dev/null | jq -r .[].schedule_time)"
                local snapshot_interval="$(rbd mirror snapshot schedule ls --pool $BUILTIN_BACKPOOL --image $img_name --cluster $self_site 2>/dev/null)"
                [ -n "$snapshot_interval" ] || snapshot_interval="$(rbd mirror snapshot schedule ls --pool $BUILTIN_BACKPOOL --image $img_name --cluster $peer_site 2>/dev/null)"
                local self_sync="next sync ${next_schedule#20*-}(${snapshot_interval#every })"
            fi
        else
            local self_behind=$(echo $self_status | jq -r ".[] | select(.name == \"${img_name}\").description" | awk -F', ' '{print $2}' | jq -r .entries_behind_primary 2>/dev/null)
            if [ -n "$self_behind" ] ; then
                if [ "$self_behind" = "0" ] ; then
                    self_sync="synced"
                else
                    self_sync="${self_behind:-unknown} entries behind"
                fi
            fi
        fi

        if [ "$(echo $vol_info | jq -r .mirroring.mode)" = "snapshot" ] ; then
            if [  "$peer_desc" != "local image is primary" ] ; then
                local next_schedule="$(rbd mirror snapshot schedule status --pool $BUILTIN_BACKPOOL --image $img_name --cluster $self_site --format json 2>/dev/null | jq -r .[].schedule_time)"
                [ -n "$next_schedule" ] || next_schedule="$(rbd mirror snapshot schedule status --pool $BUILTIN_BACKPOOL --image $img_name --cluster $peer_site --format json 2>/dev/null | jq -r .[].schedule_time)"
                local snapshot_interval="$(rbd mirror snapshot schedule ls --pool $BUILTIN_BACKPOOL --image $img_name --cluster $self_site 2>/dev/null)"
                [ -n "$snapshot_interval" ] || snapshot_interval="$(rbd mirror snapshot schedule ls --pool $BUILTIN_BACKPOOL --image $img_name --cluster $peer_site 2>/dev/null)"
                local peer_sync="next sync ${next_schedule#20*-}(${snapshot_interval#every })"
            fi
        else
            local peer_behind=$(echo $peer_status | jq -r ".[] | select(.name == \"${img_name}\").description" | awk -F', ' '{print $2}' | jq -r .entries_behind_primary 2>/dev/null)
            if [ -n "$peer_behind" ] ; then
                if [ "$peer_behind" = "0" ] ; then
                    peer_sync="synced"
                else
                    peer_sync="${peer_behind:-unknown} entries behind"
                fi
            fi
        fi
        local vol_name=$(echo $vols | jq -r ".[] | select(.ID == \"${vol_id}\").Name")
        local vol_status=$(echo $vols | jq -r ".[] | select(.ID == \"${vol_id}\").Status")
        local vol_size=$(echo $vols |  jq -r ".[] | select(.ID == \"${vol_id}\").Size")G
        [ "$vol_size" != "G" ] || vol_size=$(rbd info $BUILTIN_BACKPOOL/$img_name --format json | jq -r .size)B
        local device=$(echo $vols | jq -r ".[] | select(.ID == \"${vol_id}\").\"Attached to\"[0].device")
        local srv_id=$(echo $vols | jq -r ".[] | select(.ID == \"${vol_id}\").\"Attached to\"[0].server_id")
        local host=$(echo "$ins;" | grep ${srv_id:-NOSRVID} | awk '{print $2}')
        [ "$device" = "null" -o -z "$host" ] || vol_attach="$device on $host"

        if [ "$vol_status" == "in-use" ] ; then
            device=$(echo $vols | jq -r ".[] | select(.ID == \"${vol_id}\").\"Attached to\"[0].device")
            srv_id=$(echo $vols | jq -r ".[] | select(.ID == \"${vol_id}\").\"Attached to\"[0].server_id")
            host=$(echo "$ins" | grep ${srv_id:-NOSRVID} | awk '{print $2}')
        fi
        echo "${vol_id},${vol_mode},${vol_name},${vol_size},${device},${host},${self_sync},${img_state},${peer_sync},${peer_img_state}" >> /tmp/${self_site}.status
        img_idx=$(( img_idx + 1 ))
    done

    cat /tmp/${self_site}.status | sort -t"," -k6 |  while read -r line ; do
        local vol_id=$(echo $line | cut -d"," -f 1)
        local vol_mode=$(echo $line | cut -d"," -f 2)
        local vol_name=$(echo $line | cut -d"," -f 3)
        local vol_size=$(echo $line | cut -d"," -f 4)
        local device=$(echo $line | cut -d"," -f 5)
        local host=$(echo $line | cut -d"," -f 6)
        local self_sync=$(echo $line | cut -d"," -f 7)
        local img_state=$(echo $line | cut -d"," -f 8)
        local peer_sync=$(echo $line | cut -d"," -f 9)
        local peer_img_state=$(echo $line | cut -d"," -f 10)

        local vol_attach=
        if [ "x$host" = "x" -o "x$host" = "xnull" -o "x$host" != "x$prev_host" ] ; then
            printf "%s\n" $border
        fi

        if [ -n "$device" -a -n "$host" ] ; then
            vol_attach="$device on $host"
        fi
        printf "| %36s%10s %44s |\n" "${vol_id}" "(${vol_mode})" "${vol_name}(${vol_size}) ${vol_attach}"
        printf "| %29s %14s | %29s %14s |\n" "$self_sync" "$img_state" "$peer_sync" "$peer_img_state"
        prev_host=$host
    done
    printf "%s\n" $border
}

ceph_mirror_promoted_instance_list()
{
    local mirror_dir=/var/lib/ceph/rbd-mirror
    local servers=$(ls -1 ${mirror_dir}/* 2>/dev/null)

    for srv in $servers ; do
        local server_info=$(cat $srv)
        local name=$(echo $server_info | jq -r .name)
        local project=$(echo $server_info | jq -r .project_name)
        local flavor=$(echo $server_info | jq -r ".flavor.name? // .flavor" | cut -d" " -f1)
        local network=$(echo $server_info | jq -r | grep addresses -A1 | tail -1 | cut -d":" -f1 | xargs)
        local volume_ids=$(echo $server_info | jq -r "(.volumes_attached // .attached_volumes)[].id")
        local vols_promoted=true

        for vid in $volume_ids ; do
            img_name="volume-$vid"
            if Quiet rbd info $BUILTIN_BACKPOOL/$img_name 2>/dev/null ; then
                if [ "$(rbd info $BUILTIN_BACKPOOL/$img_name --format json | jq -r .mirroring.primary)" = "true" ] ; then
                    continue
                else
                    vols_promoted=false
                fi
            else
                vols_promoted=false
            fi

        done

        if [ "$vols_promoted" = "true" ] ; then
            if [ "$VERBOSE" == "1" ] ; then
                echo "$name,$project,$flavor,$network,$(echo $volume_ids)"
            else
                echo "$name"
            fi
        elif [ "$VERBOSE" != "1" ] ; then
            # stdout is the list the CLI offers; the CLI runs the verbose listing too, so say it once
            echo "skipped $name: not all of its volumes are primary on this site ($(echo $volume_ids))" >&2
        fi
    done
}

ceph_mirror_create_server()
{
    local mirror_dir=/var/lib/ceph/rbd-mirror

    for srv in $* ; do
        local server_info=$(cat $mirror_dir/$srv)
        local name=$(echo $server_info | jq -r .name)
        local project=$(echo $server_info | jq -r .project_name)
        local flavor=$(echo $server_info | jq -r ".flavor.name? // .flavor" | cut -d" " -f1)
        local network=$(echo $server_info | jq -r | grep addresses -A1 | tail -1 | cut -d":" -f1 | xargs)
        local volume_ids=$(echo $server_info | jq -r "(.volumes_attached // .attached_volumes)[].id")
        local bootable_vid=
        local vol_status=

        $OPENSTACK flavor list --format value -c Name | grep -q "$flavor" || echo "Mirror site has no flavor: $flavor"

        for vid in $volume_ids ; do
            local vol_info=$($OPENSTACK volume show $vid --format json)
            if [ "$(echo $vol_info | jq -r .bootable)" = "true" ] ; then
                bootable_vid=$vid
                vol_status=$(echo $vol_info | jq -r .status)
                break
            fi
        done

        local server_id=$($OPENSTACK server list --project $project --format value -c Name -c ID | grep "$name" | cut -d" " -f1)
        if [ -n "$bootable_vid" -a "$vol_status" != "in-use" ] ; then
            if [ "x$server_id" = "x" ] ; then
                server_id=$(OS_PROJECT_NAME=$project $OPENSTACK server create --network $network --flavor $flavor --volume $bootable_vid --wait --format value -c id $name)
                if [ "x$server_id" = "x" ] ; then
                    echo "failed to create service instance" && continue
                else
                    echo "created server: $name ${server_id:-EMPTYSERVERID}"
                fi
            else
                if $OPENSTACK server show $server_id --format json | jq -r "(.volumes_attached // .attached_volumes)[].id" | grep -q "$bootable_vid" ; then
                    echo "server existed: $name ${server_id:-EMPTYSERVERID}"
                else
                    echo "please manually fix duplicated server name: $server" && continue
                fi
            fi
        else
            if [ -n "$server_id" ] ; then
                $OPENSTACK server start ${server_id:-EMPTYSERVERID} 2>/dev/null
            else
                echo "bootable volume image of server ($name ${server_id:-EMPTYSERVERID}) is not yet mirrored" && continue
            fi
        fi

        local server_status=$($OPENSTACK server show ${server_id:-EMPTYSERVERID} --format value -c status)
        # server start is async
        for i in {1..12} ; do
            [ "$server_status" = "SHUTOFF" ] || break
            sleep 5
            server_status=$($OPENSTACK server show ${server_id:-EMPTYSERVERID} --format value -c status)
        done
        if [ -z "$server_status" ] ; then
            echo "unable to create server: $name"
        elif [ "$server_status" = "SHUTOFF" ] ; then
            echo "unable to start server ($name ${server_id:-EMPTYSERVERID}) as not all of its volumes were promoted"
        elif [ "$server_status" = "ERROR" ] ; then
            $OPENSTACK server delete ${server_id:-EMPTYSERVERID} 2>/dev/null
            echo "deleted server ($name ${server_id:-EMPTYSERVERID}) in ERROR state"
            echo "make sure all volumes belonging to this server were promoted to primary"
        else
            for vid in $volume_ids ; do
                local vol_info=$($OPENSTACK volume show $vid --format json)
                if [ "$vid" != "$bootable_vid" -a "$($OPENSTACK volume show $vid --format json | jq -r .status)" = "available" ] ; then
                    if $OPENSTACK server add volume ${server_id:-EMPTYSERVERID} $vid ; then
                        echo "attached server $name with volume: $vid"
                    else
                        echo "unable to attach server: $name with volume: $vid"
                    fi
                fi
            done
        fi
    done
}

# true once the local copy of snapshot-mode image $1 holds, complete, the
# demotion snapshot just taken on peer $2; false at deadline $3 (a $SECONDS value).
# A non-forced promote alone is not enough: Ceph also allows it while the local
# image still sits on its own older demotion snapshot.
ceph_mirror_demote_synced_wait()
{
    local img_name=$1
    local peer_vip=$2
    local deadline=$3
    local sshcmd="ssh -o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no"
    local newest='[.[] | select(.namespace.type == "mirror")] | sort_by(.id) | last'

    # primary-demoted snapshots carry no primary_snap_id
    local demote_id=
    demote_id=$(timeout 60 $sshcmd root@${peer_vip:-emptyIp} "rbd snap ls --all --format json $BUILTIN_BACKPOOL/$img_name" 2>/dev/null | jq -r "$newest | select(.namespace.state == \"demoted\" and (.namespace | has(\"primary_snap_id\") | not)) | .id" 2>/dev/null)
    if [ -z "$demote_id" ] ; then
        echo "Error: cannot confirm $BUILTIN_BACKPOOL/$img_name is demoted on the peer site, not promoting it" >&2
        return 1
    fi

    local snap=
    while : ; do
        snap=$(timeout 30 rbd snap ls --all --format json $BUILTIN_BACKPOOL/$img_name 2>/dev/null | jq -c "$newest | .namespace" 2>/dev/null)
        if echo "$snap" | jq -e --argjson id $demote_id '.state == "demoted" and .complete == true and .primary_snap_id == $id' >/dev/null 2>&1 ; then
            return 0
        fi
        [ $SECONDS -lt $deadline ] || break
        sleep 5
    done

    echo "Error: $BUILTIN_BACKPOOL/$img_name has not copied the peer's demotion snapshot $demote_id ($(echo "$snap" | jq -r '"local: \(.state) complete=\(.complete) primary_snap_id=\(.primary_snap_id // "none")"' 2>/dev/null)), not promoting it" >&2
    return 1
}

# promote $BUILTIN_BACKPOOL/$1, retrying while the demotion propagates
# $2: [--force]
# $3: deadline in $SECONDS to keep retrying until after the first 10 tries.
#     A journal image refuses a non-forced promote until it has replayed the
#     peer's demotion, so for it the retries are the sync wait.
ceph_mirror_image_promote_retry()
{
    local img_name=$1
    local rbdflg=$2
    local deadline=${3:-0}
    local err tries=0

    while : ; do
        sleep 10
        err=$(rbd mirror image promote $rbdflg $BUILTIN_BACKPOOL/$img_name 2>&1 >/dev/null) && return 0
        tries=$(( tries + 1 ))
        [ $tries -lt 10 ] || [ $SECONDS -lt $deadline ] || break
    done

    echo "Error: failed to promote $BUILTIN_BACKPOOL/$img_name: $err" >&2
    return 1
}

# A journal image has no demotion snapshot to wait for; check that the peer did
# demote it, so a promote that can never succeed does not wait out the deadline.
ceph_mirror_peer_demoted_check()
{
    local img_name=$1
    local peer_vip=$2
    local sshcmd="ssh -o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no"

    if [ "$(timeout 60 $sshcmd root@${peer_vip:-emptyIp} "rbd info $BUILTIN_BACKPOOL/$img_name --format json" 2>/dev/null | jq -r .mirroring.primary 2>/dev/null)" = "false" ] ; then
        return 0
    fi
    echo "Error: cannot confirm $BUILTIN_BACKPOOL/$img_name is demoted on the peer site, not promoting it" >&2
    return 1
}

# Images $2.. could not be promoted here. Promote each back on the peer if the
# peer demoted it, so that none is left primary on neither site, then name the
# VMs that use them: a VM whose other volumes were promoted here can start on
# neither site until those go back to the peer too.
ceph_mirror_peer_repromote()
{
    local peer_vip=$1
    shift
    local mirror_dir=/var/lib/ceph/rbd-mirror
    local sshcmd="ssh -o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no"
    local img_name state srv srvs="" vid here rc=0

    for img_name in "$@" ; do
        # not through Quiet: its eval would run the \$(...) here instead of on the peer
        state=$($sshcmd root@${peer_vip:-emptyIp} "if [ \"\$(rbd info $BUILTIN_BACKPOOL/$img_name --format json | jq -r .mirroring.primary)\" = true ] ; then echo kept ; elif rbd mirror image promote $BUILTIN_BACKPOOL/$img_name >/dev/null 2>&1 ; then echo promoted ; fi" 2>/dev/null)
        case "$state" in
            kept) echo "Error: $BUILTIN_BACKPOOL/$img_name was not promoted on local site, peer site $peer_vip did not demote it" >&2 ;;
            promoted) echo "Error: $BUILTIN_BACKPOOL/$img_name was not promoted on local site, promoted it back on peer site $peer_vip" >&2 ;;
            *) echo "Error: $BUILTIN_BACKPOOL/$img_name is primary on neither site, run 'rbd mirror image promote $BUILTIN_BACKPOOL/$img_name' on peer site $peer_vip" >&2
               rc=1 ;;
        esac
        srvs="$srvs $(grep -l "${img_name#volume-}" $mirror_dir/* 2>/dev/null)"
    done

    for srv in $(printf '%s\n' $srvs | sort -u) ; do
        here=
        for vid in $(jq -r "(.volumes_attached // .attached_volumes)[].id" $srv) ; do
            if [ "$(rbd info $BUILTIN_BACKPOOL/volume-$vid --format json 2>/dev/null | jq -r .mirroring.primary)" = "true" ] ; then
                here="$here volume-$vid"
            fi
        done
        if [ -n "$here" ] ; then
            echo "VM $(jq -r .name $srv) can start on neither site: run 'hex_cli -c storage -c mirror -c promote -c normal -c volume' on peer site $peer_vip for$here, then start it there" >&2
        else
            echo "VM $(jq -r .name $srv) stays on peer site $peer_vip, start it there if it is stopped" >&2
        fi
    done
    return $rc
}

# params:
# $1: volume id
# $2: normal|force
ceph_mirror_promote_image()
{
    local id=${1#volume-}
    local name=volume-${id}
    local rc=0
    local mode=${2:-normal}
    local status=$(rbd mirror pool status $BUILTIN_BACKPOOL --verbose --format json 2>/dev/null)
    local img_idx=0
    local img_num=$(echo $status | jq '.images | length')
    img_num=${img_num:-0}
    local sshcmd="ssh -o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no"
    local peer_vip=$(ceph_mirror_peer_vip)

    if [ "$mode" = "force" ] ; then
        local rbdflg="--force"
        while [ $img_idx -lt $img_num ] ; do
            local img_name=$(echo $status | jq -r --arg idx $img_idx '.images[$idx | tonumber].name')
            if [ "$img_name" = "$name" -a "$(rbd info $BUILTIN_BACKPOOL/$img_name --format json | jq -r .mirroring.primary)" = "false" ] ; then
                echo "$mode promote $BUILTIN_BACKPOOL/$img_name on local site"
                for i in {1..10} ; do
                    sleep 10
                    Quiet rbd mirror image promote $rbdflg $BUILTIN_BACKPOOL/$img_name 2>/dev/null && break
                done

                if timeout 3 $sshcmd root@${peer_vip:-emptyIp} "exit 0" 2>/dev/null ; then
                    Quiet $sshcmd root@${peer_vip:-emptyIp} "$HEX_SDK ceph_mirror_demote_image $id $mode" || rc=1
                else
                    echo "remote site $peer_vip unreachable"
                fi
                break
            fi
            img_idx=$(( img_idx + 1 ))
        done
    else
        local rbdflg=
        while [ $img_idx -lt $img_num ] ; do
            local img_name=$(echo $status | jq -r --arg idx $img_idx '.images[$idx | tonumber].name')
            local img_info=
            img_info=$(rbd info $BUILTIN_BACKPOOL/$img_name --format json)
            if [ "$img_name" = "$name" -a "$(echo $img_info | jq -r .mirroring.primary)" = "false" ] ; then
                ceph_mirror_peer_check "$peer_vip" || return 1
                Quiet $sshcmd root@$peer_vip "$HEX_SDK ceph_mirror_demote_image $id $mode" || rc=1
                local deadline=$(( SECONDS + ${CEPH_MIRROR_PROMOTE_SYNC_TIMEOUT:-600} ))
                local img_mode
                img_mode=$(echo $img_info | jq -r .mirroring.mode)
                local promoted=
                if [ "$img_mode" = "snapshot" ] ; then
                    ceph_mirror_demote_synced_wait $img_name $peer_vip $deadline &&
                        echo "$mode promote $BUILTIN_BACKPOOL/$img_name on local site" &&
                        ceph_mirror_image_promote_retry $img_name "$rbdflg" && promoted=1
                else
                    ceph_mirror_peer_demoted_check $img_name $peer_vip &&
                        echo "$mode promote $BUILTIN_BACKPOOL/$img_name on local site" &&
                        ceph_mirror_image_promote_retry $img_name "$rbdflg" $deadline && promoted=1
                fi
                if [ -z "$promoted" ] ; then
                    rc=1
                    ceph_mirror_peer_repromote $peer_vip $img_name
                fi
            fi
            img_idx=$(( img_idx + 1 ))
        done
    fi
    return $rc
}

# params:
# $1: normal/force
ceph_mirror_demote_image()
{
    local id=${1#volume-}
    local name=volume-${id}
    local rc=0
    local mode=${2:-normal}
    local status=$(rbd mirror pool status $BUILTIN_BACKPOOL --verbose --format json 2>/dev/null)
    local img_idx=0
    local img_num=$(echo $status | jq '.images | length')
    img_num=${img_num:-0}

    while [ $img_idx -lt $img_num ] ; do
        local img_name=$(echo $status | jq -r --arg idx $img_idx '.images[$idx | tonumber].name')
        if [ "$img_name" = "$name" ] ; then
            local vol=$($OPENSTACK volume show $id -f json)
            local servers stuck server
            servers=$(echo $vol | jq -r ".attachments[].server_id" | sort -u)
            stuck=$(_ceph_mirror_server_stop $servers)
            for server in $stuck ; do
                echo "VM $server did not stop ($BUILTIN_BACKPOOL/$img_name)"
                rc=1
            done
            if [ -n "$stuck" ] && [ "$mode" != "force" ] ; then
                echo "$BUILTIN_BACKPOOL/$img_name left primary"
                break
            fi
            if [ "$mode" = "force" ] ; then
                Quiet -n rbd mirror image demote $BUILTIN_BACKPOOL/$img_name
                Quiet -n rbd mirror image resync $BUILTIN_BACKPOOL/$img_name
            else
                ( rbd config image set $BUILTIN_BACKPOOL/$img_name rbd_cache_block_writes_upfront true ; rbd config image set $BUILTIN_BACKPOOL/$img_name rbd_cache_block_writes_upfront false ; rbd mirror image demote $BUILTIN_BACKPOOL/$img_name) >/dev/null 2>&1 &
                pids[${img_idx}]=$!
            fi
            break
        fi
        img_idx=$(( img_idx + 1 ))
    done
    if [ "$mode" != "force" ] ; then
        for p in ${pids[*]} ; do
            wait $p && echo "RBD journal upfronted ($p)"
        done
    fi

    local self_site=$(find /etc/ceph/ -type l -name *-site.conf | sed  -e "s;.*/;;" -e "s/.conf//")
    ceph_mirror_daemon_restart $self_site
    return $rc
}

# params:
# $1: normal/force
ceph_mirror_promote_site()
{
    local rc=0
    local mode=${1:-normal}
    local status=$(rbd mirror pool status $BUILTIN_BACKPOOL --verbose --format json 2>/dev/null)
    local img_idx=0
    local img_num=$(echo $status | jq '.images | length')
    img_num=${img_num:-0}
    local sshcmd="ssh -o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no"
    local peer_vip=$(ceph_mirror_peer_vip)

    if [ "$mode" = "force" ] ; then
        local rbdflg="--force"
        while [ $img_idx -lt $img_num ] ; do
            local img_name=$(echo $status | jq -r --arg idx $img_idx '.images[$idx | tonumber].name')
            if [ "$(rbd info $BUILTIN_BACKPOOL/$img_name --format json | jq -r .mirroring.primary)" = "false" ] ; then
                echo "$mode promote $BUILTIN_BACKPOOL/$img_name on local site"
                for i in {1..10} ; do
                    sleep 10
                    Quiet rbd mirror image promote $rbdflg $BUILTIN_BACKPOOL/$img_name 2>/dev/null && break
                done
            fi
            img_idx=$(( img_idx + 1 ))
        done
        if timeout 3 $sshcmd root@${peer_vip:-emptyIp} "exit 0" 2>/dev/null ; then
            Quiet $sshcmd root@${peer_vip:-emptyIp} "$HEX_SDK ceph_mirror_demote_site $mode" || rc=1
        else
            echo "remote site $peer_vip unreachable"
        fi
    else
        local rbdflg=
        ceph_mirror_peer_check "$peer_vip" || return 1
        Quiet $sshcmd root@$peer_vip "$HEX_SDK ceph_mirror_demote_site $mode" || rc=1
        local deadline=$(( SECONDS + ${CEPH_MIRROR_PROMOTE_SYNC_TIMEOUT:-600} ))
        local failed=
        while [ $img_idx -lt $img_num ] ; do
            local img_name=$(echo $status | jq -r --arg idx $img_idx '.images[$idx | tonumber].name')
            local img_info=
            img_info=$(rbd info $BUILTIN_BACKPOOL/$img_name --format json)
            if [ "$(echo $img_info | jq -r .mirroring.primary)" = "false" ] ; then
                if [ "$(echo $img_info | jq -r .mirroring.mode)" = "snapshot" ] ; then
                    if ceph_mirror_demote_synced_wait $img_name $peer_vip $deadline ; then
                        echo "$mode promote $BUILTIN_BACKPOOL/$img_name on local site"
                        local promote_start=$SECONDS
                        ceph_mirror_image_promote_retry $img_name "$rbdflg" || failed="$failed $img_name"
                        # the site-wide sync wait budget is not spent on promoting
                        deadline=$(( deadline + SECONDS - promote_start ))
                    else
                        failed="$failed $img_name"
                    fi
                # a journal image's promote retries spend the shared budget
                elif ceph_mirror_peer_demoted_check $img_name $peer_vip ; then
                    echo "$mode promote $BUILTIN_BACKPOOL/$img_name on local site"
                    ceph_mirror_image_promote_retry $img_name "$rbdflg" $deadline || failed="$failed $img_name"
                else
                    failed="$failed $img_name"
                fi
            fi
            img_idx=$(( img_idx + 1 ))
        done
        if [ -n "$failed" ] ; then
            rc=1
            ceph_mirror_peer_repromote $peer_vip $failed
        fi
    fi
    return $rc
}

# params:
# $1: normal/force
ceph_mirror_demote_site()
{
    local rc=0
    local mode=${1:-normal}
    local status=$(rbd mirror pool status $BUILTIN_BACKPOOL --verbose --format json 2>/dev/null)
    local img_idx=0
    local img_num=$(echo $status | jq '.images | length')
    img_num=${img_num:-0}

    local image_servers=()
    local servers=""
    local stuck server image_stuck
    while [ $img_idx -lt $img_num ] ; do
        local img_name=$(echo $status | jq -r --arg idx $img_idx '.images[$idx | tonumber].name')
        local vol=$($OPENSTACK volume show ${img_name#volume-} -f json)
        image_servers[img_idx]=$(echo $vol | jq -r ".attachments[].server_id")
        servers="$servers ${image_servers[$img_idx]}"
        img_idx=$(( img_idx + 1 ))
    done
    # a guest still running when its image is demoted gets a read-only disk
    servers=$(printf '%s\n' $servers | sort -u)
    stuck=$(_ceph_mirror_server_stop $servers)
    [ -z "$stuck" ] || rc=1
    img_idx=0

    while [ $img_idx -lt $img_num ] ; do
        img_name=$(echo $status | jq -r --arg idx $img_idx '.images[$idx | tonumber].name')
        echo "$mode demote $BUILTIN_BACKPOOL/$img_name pool on peer site"
        image_stuck=
        for server in ${image_servers[$img_idx]} ; do
            if echo "$stuck" | grep -qx "$server" ; then
                echo "VM $server did not stop ($BUILTIN_BACKPOOL/$img_name)"
                image_stuck=1
            fi
        done
        if [ -n "$image_stuck" ] && [ "$mode" != "force" ] ; then
            echo "$BUILTIN_BACKPOOL/$img_name left primary"
            img_idx=$(( img_idx + 1 ))
            continue
        fi
        if [ "$mode" = "force" ] ; then
            Quiet -n rbd mirror image demote $BUILTIN_BACKPOOL/$img_name
            Quiet -n rbd mirror image resync $BUILTIN_BACKPOOL/$img_name
        else
            ( rbd config image set $BUILTIN_BACKPOOL/$img_name rbd_cache_block_writes_upfront true ; rbd config image set $BUILTIN_BACKPOOL/$img_name rbd_cache_block_writes_upfront false ; rbd mirror image demote $BUILTIN_BACKPOOL/$img_name) >/dev/null 2>&1 &
            pids[${img_idx}]=$!
        fi

        img_idx=$(( img_idx + 1 ))
    done
    if [ "$mode" != "force" ] ; then
        for p in ${pids[*]} ; do
            wait $p && echo "RBD journal upfronted ($p)"
        done
    fi

    local self_site=$(find /etc/ceph/ -type l -name *-site.conf | sed  -e "s;.*/;;" -e "s/.conf//")
    ceph_mirror_daemon_restart $self_site
    return $rc
}

# Poll until the servers are SHUTOFF or $1 seconds pass; print the ones that are not.
_ceph_mirror_server_wait_shutoff()
{
    local deadline=$(( SECONDS + $1 ))
    shift
    local left="$*"
    local id still
    while [ -n "$left" ] ; do
        still=
        for id in $left ; do
            [ "$($OPENSTACK server show "$id" -f value -c status 2>/dev/null)" = "SHUTOFF" ] || still="$still $id"
        done
        left=${still# }
        if [ -z "$left" ] || [ $SECONDS -ge $deadline ] ; then
            break
        fi
        sleep 5
    done
    [ -z "$left" ] || printf '%s\n' $left
}

# Stop the servers and wait for SHUTOFF. A stop that never completes leaves the
# server ACTIVE in powering-off, where another stop is refused, so reset it to
# active and stop it again. Print the servers that still did not stop.
_ceph_mirror_server_stop()
{
    local id late
    local asked=
    for id in "$@" ; do
        if [ "$($OPENSTACK server show "$id" -f value -c status 2>/dev/null)" != "SHUTOFF" ] ; then
            $OPENSTACK server stop "$id" >/dev/null 2>&1
            asked="$asked $id"
        fi
    done
    late=$(_ceph_mirror_server_wait_shutoff "${CEPH_MIRROR_STOP_WAIT:-120}" $asked)
    asked=
    for id in $late ; do
        case "$($OPENSTACK server show "$id" -f value -c status 2>/dev/null)" in
            SHUTOFF) continue ;;
            ACTIVE|ERROR) Quiet -n $OPENSTACK server set --state active "$id" ;;
        esac
        $OPENSTACK server stop "$id" >/dev/null 2>&1
        asked="$asked $id"
    done
    _ceph_mirror_server_wait_shutoff "${CEPH_MIRROR_STOP_RETRY_WAIT:-180}" $asked
}

# return crush class by SCSI disk
# params: $1 - partition name (e.g.: /dev/sdb)
ceph_osd_get_class()
{
    local dev=$1
    if ceph-volume lvm list --format json | jq -r ".[][] | select(.devices[] == \"$dev\").devices[]" | grep -q "^${dev}$" ; then
        :
    elif echo $dev | grep -q 'sd' ; then
        dev=$(echo $dev | sed -e 's/[0-9]*$/1/g')
    elif echo $dev | grep -q 'nvme' ; then
        dev="$(echo $dev | grep -oe '/dev/nvme[0-9]\+n[0-9]\+')p1"
    fi

    local osd_id=$(ceph_osd_get_id $dev)
    [ -n "$osd_id" ] || return 1
    local class_type=$($CEPH osd tree -f json | jq -r --arg OSDID $osd_id '.nodes[] | select((.id == ($OSDID | tonumber))).device_class')
    echo -n $class_type
}

# list osd id by partition
# params: $1 - partition name (e.g.: /dev/sdd1)
# return: int (e.g.: 1)
ceph_osd_get_id()
{
    local dev=$1
    # check if device exists
    [ -n "$(readlink -e $dev)" ] || Error "no such device $dev"

    local uuid=$(GetBlkUuid $dev)
    [ "x$uuid" != "x" ] || Error "$dev uuid not found"

    # get osd_id from device osd map
    if [ -f $CEPH_OSD_MAP ] ; then
        local id0=$(cat $CEPH_OSD_MAP | grep $dev | awk '{print $2}')
        if [ -n "$id0" ] ; then
            if grep "$dev" $CEPH_OSD_MAP | grep -q "$uuid" ; then
                # while quorum is not formed (ex: powercycling), any further ceph operation is unnecessary
                # ceph-volume raw list could be wrong
                if ! $CEPH -s >/dev/null 2>&1 || [ "x$($CEPH osd find $id0 | jq -r .crush_location.host)" = "x$HOSTNAME" ] ; then
                    echo -n $id0
                    return 0
                fi
            fi
        fi
    fi

    # get osd_id from mount point map
    local id1=$(lsblk $dev -d -n -o MOUNTPOINT | grep -m 1 -oe '[0-9]\+$')
    if [ -n "$id1" ] ; then
        echo -n $id1
        return 0
    fi

    # get osd_id from ceph osd dump
    local id2=$($CEPH osd dump | grep "$uuid" 2>/dev/null | grep -oe '^osd\.[0-9]\+' | grep -m 1 -oe '[0-9]\+')
    if [ -n "$id2" ] ; then
        echo -n $id2
        return 0
    fi

    # get osd_id from ceph-volume lvm
    local id3=$(ceph-volume lvm list --format json | jq -r ".[][] | select(.devices[] == \"$dev\").tags.\"ceph.osd_id\"")
    num_re='^[0-9]+$'
    if [[ $id3 =~ $num_re ]] ; then
        echo -n $id3
        return 0
    fi

    # in case of fresh install when there's no osd_id for newly-prepared data disks, create a new one
    local retrycnt=30
    local id4=$($CEPH osd new $uuid 2>/dev/null)
    while [ -z "$id4" ] ; do
        sleep 1
        id4=$($CEPH osd new $uuid 2>/dev/null)
        [ "$retrycnt" -gt 0 ] || break
        retrycnt=$((retrycnt-1))
    done
    echo -n $id4
    return 0
}

ceph_osd_get_ids()
{
    # get osd ids by disk
    # params: $1 - disk name (e.g.: /dev/sdd)
    # return: osd ids (1 2 3 ...)

    local dev="$1"
    local part_num=$(( $(ListNumOfPartitions $dev) / 2 ))
    if [ $part_num -gt 0 ] ; then
        local part_enum="$(seq 1 $part_num)"
    else
        local part_enum=$part_num
    fi

    local result=""
    local is_first="true"
    local osd_id=""
    for i in $part_enum ; do
        osd_id=""
        if [ $i -eq 0 ] ; then
            osd_id=$(ceph_osd_get_id ${dev})
        else
            if [[ "$dev" =~ nvme.n. ]] ; then
                osd_id=$(ceph_osd_get_id ${dev}p${i})
            elif [[ "$dev" =~ nvme ]] ; then
                osd_id=$(ceph_osd_get_id ${dev}n1p${i})
            else
                osd_id=$(ceph_osd_get_id ${dev}${i})
            fi
        fi

        if [ -n "$osd_id" ] ; then
            if [[ "$is_first" == "true" ]] ; then
                result="$osd_id"
                is_first="false"
            else
                result="${result} ${osd_id}"
            fi
        fi
    done

    echo -n "$result"
}

ceph_osd_get_datapart()
{
    local metapart=$1
    local datapart=
    # check if osd meta partition exists
    [ -n "$(readlink -e $metapart)" ] || return 1
    datapart_partuuid=$(grep $metapart $CEPH_OSD_MAP 2>/dev/null | cut -d" " -f4)
    datapart=$(ceph_osd_datapart_resolve "$datapart_partuuid" 2>/dev/null)
    if [ "x$datapart" = "x" ] ; then
        local metapart_num=$(echo ${metapart} | grep -o "[0-9]$")
        local metapart_stem=$(echo ${metapart} | sed "s/[0-9]$//")
        datapart=${metapart_stem}$((metapart_num + 2))
    fi

    echo -n $datapart
}

ceph_osd_get_datapartuuid()
{
    local metapart=$1
    local datapart="$(ceph_osd_get_datapart "$metapart")"
    local datapart_partuuid="$(ceph_osd_partuuid_of "$datapart")"
    echo -n "$datapart_partuuid"
}

# Remount a single down OSD whose metadata dir is missing or unmounted. Scoped
# to one OSD: unlike ceph_osd_remount it never stops or
# unmounts any other OSD on the host. Non-destructive -- it only mounts and
# re-links, and refuses to act if the data partition cannot be resolved.
# params: $1 - osd id
# returns: 0 on success, 1 if it could not be repaired safely
ceph_osd_remount_one()
{
    local osd_id=$1
    local osdpth=/var/lib/ceph/osd
    local osd_dir=$osdpth/ceph-$osd_id

    local line=$(awk -v id="$osd_id" '$2 == id { print ; exit }' $CEPH_OSD_MAP 2>/dev/null)
    if [ -z "$line" ] ; then
        log_error "ceph_osd_remount_one: osd.$osd_id: no entry in $CEPH_OSD_MAP"
        return 1
    fi
    local metapart=$(echo "$line" | cut -d" " -f1)
    local datauuid=$(echo "$line" | cut -d" " -f4)

    if [ ! -e "$metapart" ] ; then
        log_error "ceph_osd_remount_one: osd.$osd_id: metapart $metapart is absent"
        return 1
    fi
    # confirm the data device is really there before touching anything
    if ! ceph_osd_datapart_resolve "$datauuid" >/dev/null 2>&1 ; then
        log_error "ceph_osd_remount_one: osd.$osd_id: datapart $datauuid resolves to no device -- not repairing"
        return 1
    fi
    # a change event lets 61-cube-ceph-partuuid.rules re-create a lost link
    if [ ! -e "/dev/disk/by-partuuid/$datauuid" ] ; then
        udevadm trigger --action=change "$(ceph_osd_datapart_resolve "$datauuid")" 2>/dev/null
        udevadm settle --timeout=30 2>/dev/null
        if [ ! -e "/dev/disk/by-partuuid/$datauuid" ] ; then
            log_error "ceph_osd_remount_one: osd.$osd_id: /dev/disk/by-partuuid/$datauuid still missing after a udev refresh -- inspect the disk before taking any repair action"
            return 1
        fi
    fi

    if systemctl is-active ceph-osd@$osd_id -q ; then
        $CEPH tell osd.$osd_id compact >/dev/null 2>&1 || true
        systemctl stop ceph-osd@$osd_id || true
    fi
    umount $osd_dir 2>/dev/null || true

    mkdir -p $osd_dir
    chmod 0755 $osd_dir
    if ! mount $metapart $osd_dir ; then
        log_error "ceph_osd_remount_one: osd.$osd_id: failed to mount $metapart"
        return 1
    fi

    if [ "x$(readlink $osd_dir/block)" != "x/dev/disk/by-partuuid/$datauuid" ] ; then
        unlink $osd_dir/block 2>/dev/null
        (cd $osd_dir && ln -sf /dev/disk/by-partuuid/$datauuid block)
        chown -h ceph:ceph $osd_dir/block 2>/dev/null
    fi

    log_warning "ceph_osd_remount_one: osd.$osd_id remounted from $metapart"
    return 0
}

# List local OSDs whose on-disk state is damaged but which ceph may still report
# as merely down: metadata dir unmounted/empty, or block missing/dangling while
# the data device is demonstrably still present. Reports, never repairs.
ceph_osd_damaged_list()
{
    local osdpth=/var/lib/ceph/osd
    local line dev id metauuid datauuid osd_dir

    [ -s $CEPH_OSD_MAP ] || return 0
    while read -r dev id metauuid datauuid ; do
        [ -n "${id:-}" ] || continue
        osd_dir=$osdpth/ceph-$id
        ceph_osd_datapart_resolve "$datauuid" >/dev/null 2>&1 || continue
        if [ ! -f "$osd_dir/type" ] ; then
            echo "osd.$id metadata dir not mounted ($osd_dir)"
        elif [ ! -L "$osd_dir/block" ] ; then
            echo "osd.$id block symlink missing ($osd_dir/block)"
        elif ! readlink -e "$osd_dir/block" >/dev/null 2>&1 ; then
            echo "osd.$id block symlink dangling -> $(readlink $osd_dir/block)"
        fi
    done < $CEPH_OSD_MAP
}

# params:
# --no-start to leave the remounted OSDs stopped, for the caller to start
# --stopped-only to leave the running OSDs alone, mounted and running
ceph_osd_remount()
{
    local osdpth=/var/lib/ceph/osd
    local start=1
    local stopped_only=0
    local arg
    for arg in "$@" ; do
        case "$arg" in
            --no-start) start=0 ;;
            --stopped-only) stopped_only=1 ;;
        esac
    done

    for osd_dir in $(find ${osdpth}/* -type d) ; do
        osd_id=${osd_dir##*-}
        if systemctl is-active ceph-osd@$osd_id -q ; then
            [ $stopped_only -eq 0 ] || continue
            $CEPH tell osd.$osd_id compact >/dev/null 2>&1 || true
            systemctl stop ceph-osd@$osd_id || true
        fi
        umount $osd_dir 2>/dev/null || true
    done

    while read LINE ; do
        dev=$(echo $LINE | cut -d" " -f1)
        osd_id=$(echo $LINE | cut -d" " -f2)
        datapart_partuuid=$(echo $LINE | cut -d" " -f4)
        if [ $stopped_only -eq 1 ] && systemctl is-active ceph-osd@$osd_id -q ; then
            continue
        fi
        lvm_json=$(ceph-volume lvm list $osd_id --format json)
        if echo $lvm_json | jq -r .[][].lv_uuid | grep -q "$datapart_partuuid" ; then
            :
        else
            mkdir -p ${osdpth}/ceph-${osd_id}
            chmod 0755 ${osdpth}/ceph-${osd_id}
            mount $dev $osdpth/ceph-${osd_id}
            if [ "x$(readlink $osdpth/ceph-$osd_id/block)" != "x/dev/disk/by-partuuid/$datapart_partuuid" ] ; then
                unlink $osdpth/ceph-$osd_id/block 2>/dev/null
                (cd $osdpth/ceph-$osd_id && ln -sf /dev/disk/by-partuuid/$datapart_partuuid block)
            fi
            # stopping the OSD re-reads the partition table and udev recreates the node
            udevadm settle --timeout=30 2>/dev/null || true
            chown ceph:ceph $(readlink -f /dev/disk/by-partuuid/$datapart_partuuid) 2>/dev/null || true
            [ $start -eq 0 ] || Quiet -n systemctl start ceph-osd@$osd_id
        fi
    done < $CEPH_OSD_MAP
}

ceph_osd_create_map()
{
    # create the OSD map
    # format: <device> <osd id> <metapart_uuid> <datapart_partuuid>
    # e.g., /dev/sdb1 0 xxxx-xxxx xxxx-xxxx
    local osdpth=/var/lib/ceph/osd
    local osdmap_new=$(mktemp -u /tmp/dev_osd.mapXXXX)
    local osdmap_json=$(ceph_volume_raw_list_das)

    if [ $(echo $osdmap_json | jq -r "keys[]" | wc -l) -gt 0 ] ; then
        for metapart_uuid in $(echo $osdmap_json | jq -r "keys[]") ; do
            metapart=$(readlink -f /dev/disk/by-uuid/$metapart_uuid)
            osd_id=$(echo $osdmap_json | jq -r ".\"$metapart_uuid\".osd_id")
            if [ ! -e $metapart ] ; then
                lvm_json=$(ceph-volume lvm list $osd_id --format json)
                metapart=$(echo $lvm_json | jq -r .[][].devices[] | sort -u)
                datapart=$metapart
                datapart_partuuid=$(echo $lvm_json | jq -r .[][].lv_uuid)
            else
                datapart=$(echo $osdmap_json | jq -r ".\"$metapart_uuid\".device")
                datapart_partuuid=$(ceph_osd_partuuid_of $datapart)
            fi
            if [ "${datapart_partuuid:-datapart_partuuid}" != "datapart_partuuid" ] ; then
                echo "${metapart:-metapart} ${osd_id:-osd_id} ${metapart_uuid:-metapart_uuid} ${datapart_partuuid:-datapart_partuuid}" >> $osdmap_new
            fi
        done
        cat $osdmap_new | sort -k1 > ${osdmap_new}.sorted
        unlink $osdmap_new

        # this scan can miss an OSD whose udev links are momentarily gone; keep
        # its existing entry when the data partition is still valid, otherwise
        # ceph_osd_remount leaves a healthy OSD unmounted (cubecos#1284)
        if [ -s $CEPH_OSD_MAP ] ; then
            while read -r dev id metauuid datauuid ; do
                [ -n "${id:-}" ] || continue
                awk -v i="$id" '$2==i{f=1} END{exit !f}' ${osdmap_new}.sorted && continue
                # a hung probe (2) is no proof the device is gone either (cubecos#2165)
                if ceph_osd_datapart_resolve "$datauuid" >/dev/null 2>&1 || [ $? -eq 2 ] ; then
                    log_warning "ceph_osd_create_map: osd $id missing from this scan but $datauuid still resolves to a device (or its probe hung); keeping its entry"
                    echo "$dev $id $metauuid $datauuid" >> ${osdmap_new}.sorted
                else
                    log_warning "ceph_osd_create_map: osd $id removed from $CEPH_OSD_MAP"
                fi
            done < $CEPH_OSD_MAP
            sort -k1 -o ${osdmap_new}.sorted ${osdmap_new}.sorted
        fi

        if cmp -s ${osdmap_new}.sorted $CEPH_OSD_MAP ; then
            rm -f ${osdmap_new}.sorted
        else
            mv -f ${osdmap_new}.sorted $CEPH_OSD_MAP
        fi
    fi

    # clean up broken ceph osd folders
    for osddir in $(ls -1d ${osdpth}/ceph-* 2>/dev/null) ; do
        [ -L ${osddir}/block ] || continue
        readlink -e ${osddir}/block >/dev/null 2>&1 && continue
        # the link dangles; only remove it when the data device is really gone,
        # not when udev merely lost the symlink (cubecos#1284)
        datauuid=$(basename "$(readlink ${osddir}/block 2>/dev/null)")
        if ceph_osd_datapart_resolve "$datauuid" >/dev/null 2>&1 || [ $? -eq 2 ] ; then
            log_warning "ceph_osd_create_map: ${osddir}/block dangles but $datauuid still resolves to a device (or its probe hung); keeping it"
            continue
        fi
        rm -f ${osddir}/block
        rmdir ${osddir} 2>/dev/null
    done
}

# true if data uuid $1 carries a bluestore label (belonging to osd uuid $2 if
# given); 2 when a probe hung, which is not proof there is no OSD
ceph_osd_datapart_has_osd()
{
    local osd_uuid=$2
    local dev rc
    dev=$(ceph_osd_datapart_resolve "$1")
    rc=$?
    [ $rc -eq 0 ] || return $rc
    [ -n "$dev" ] || return 1

    local label
    label=$(_ceph_probe ceph-bluestore-tool show-label --dev "$dev")
    rc=$?
    [ $rc -ne 124 ] || return 2
    [ $rc -eq 0 ] || return 1
    [ -n "$osd_uuid" ] || return 0
    echo "$label" | jq -r '.[].osd_uuid' 2>/dev/null | grep -qx "$osd_uuid"
}

# resolve a dev_osd.map data uuid to its device without going through
# /dev/disk: a GPT PARTUUID for raw OSDs, an LVM lv_uuid for encrypted
# ones. Returns 1 only when the device is genuinely absent, so callers can treat
# that as proof the OSD is gone; 2 when a probe hung and it cannot tell
# (cubecos#2165).
ceph_osd_datapart_resolve()
{
    local uuid=$1
    [ -n "$uuid" ] || return 1

    # udev's link names the partition without probing any other device, and the
    # GPT entry on disk confirms it
    local dev=$(readlink -e /dev/disk/by-partuuid/$uuid 2>/dev/null) found
    if [ -n "$dev" ] ; then
        found=$(ceph_osd_partuuid_of $dev)
        [ $? -ne 2 ] || return 2
        [ "$found" != "$uuid" ] || { echo -n "$dev" ; return 0 ; }
    fi

    # otherwise probe the DAS partitions, where raw OSD data lives, and only those
    local parts=$(_ceph_das_partitions) hung=0
    dev=
    if [ -n "$parts" ] ; then
        # blkid reads the GPT off the disk, so it resolves without the udev symlink
        dev=$(_ceph_probe blkid -o device --match-token PARTUUID=$uuid $parts)
        [ $? -ne 124 ] || hung=1
        dev=${dev%%$'\n'*}
        if [ -z "$dev" ] ; then
            dev=$(ceph_osd_datapart_scan "$uuid" "$parts")
            [ $? -ne 2 ] || hung=1
        fi
    fi
    if [ -z "$dev" ] ; then
        dev=$(_ceph_probe lvs --noheadings -o lv_path -S lv_uuid=$uuid)
        [ $? -ne 124 ] || hung=1
        dev=$(echo "$dev" | head -1 | tr -d ' ')
    fi
    if [ -z "$dev" ] ; then
        [ $hung -eq 0 ] || return 2
        return 1
    fi

    echo -n "$dev"
}

# GPT PARTUUID of partition $1, probing only for ceph_bluestore so libblkid
# cannot return "ambivalent" on raw BlueStore data (cubecos#1284); 2 when the
# probe hung
ceph_osd_partuuid_of()
{
    local dev=$1
    [ -n "$dev" ] && [ -e "$dev" ] || return 1

    local uuid
    uuid=$(_ceph_probe blkid -p -n ceph_bluestore -o value -s PART_ENTRY_UUID "$dev")
    [ $? -ne 124 ] || return 2
    [ -n "$uuid" ] || return 1

    echo -n "$uuid"
}

# partition carrying GPT PARTUUID $1, among those udev has no PARTUUID for or
# already names $1 (61-cube-ceph-partuuid.rules fills it in for an ambivalent
# partition that blkid --match-token still misses, cubecos#2004); the on-disk
# probe confirms each candidate. Only DAS partitions ($2 when the caller has
# listed them) are candidates; 2 when a probe hung and none matched.
ceph_osd_datapart_scan()
{
    local uuid=$1
    local parts=" $(echo ${2:-$(_ceph_das_partitions)}) "
    local dev found hung=0

    for dev in $(lsblk -lnpo NAME,TYPE,PARTUUID 2>/dev/null | awk -v u="$uuid" '$2 == "part" && ($3 == "" || $3 == u) { print $1 }') ; do
        [[ $parts == *" $dev "* ]] || continue
        found=$(ceph_osd_partuuid_of $dev)
        [ $? -ne 2 ] || hung=1
        if [ "$found" = "$uuid" ] ; then
            echo -n "$dev"
            return 0
        fi
    done

    [ $hung -eq 0 ] || return 2
    return 1
}

ceph_wait_for_services()
{
    local count=${1:-12}

    if ! Quiet $CEPH -s ; then
        # When HA cluster is powercycled, master node or any control node running alone has no quorum yet
        if [ $(cubectl node list -r control | wc -l) -gt 1 ] ; then
            if [ $(cmd -cv "systemctl is-active ceph-mon@\$HOSTNAME" | cut -d"|" -f3 | grep -i "^active$" | wc -l) -eq 1 ] ; then
                return 0
            fi
        fi
    fi

    for i in $(seq $count) ; do
        local fail=0
        $CEPH -s >/dev/null 2>&1 || ((fail++))
        ! ( $CEPH -s | grep -q "mgr: no daemons active" ) || ((fail++))
        ! ( $CEPH -s | grep -q "mds: 0.* up" ) || ((fail++))
        ! ( $CEPH -s | grep -q "volumes: 0.* healthy" ) || ((fail++))
        [[ $fail -ne 0 ]] || break
        sleep 10
    done

    return $fail
}

ceph_wait_for_status()
{
    local status=${1:-ok}
    local timeout=${2:-60}

    Quiet $CEPH -s || return 0

    local i=0
    while [ $i -lt $timeout ] ; do
        if $($CEPH health | grep -i -q $status) ; then
            break
        fi
        sleep 1
        i=$(expr $i + 1)
    done
}

ceph_osd_map()
{
    local osd_tree=$($CEPH osd tree -f json)

    readarray id_array <<<"$(echo $osd_tree | jq '.nodes[] | select(.type == "osd").id' | sort)"
    declare -p id_array > /dev/null
    for id in "${id_array[@]}" ; do
        id=$(echo -n $id | tr -d '\n')
        local host=$(echo $osd_tree | jq -r --arg OSDID $id '.nodes[] | select(.type == "host") | select(.children[] | select(. == ($OSDID | tonumber))).name')
        local dev=$(ssh $host sh -c "mount | grep 'ceph-$id '" 2>/dev/null | awk '{print $1}')
        echo "$id,$host,$dev"
    done
}

ceph_osd_repair()
{
    local osd_pth="/var/lib/ceph/osd/ceph-$1"

    if [ -e $osd_pth ] ; then
        Quiet -n ceph_enter_maintenance
        Quiet -n $CEPH tell osd.$1 compact
        Quiet -n systemctl stop ceph-osd@$1
        Quiet -n ceph-bluestore-tool repair --path $osd_pth
        Quiet -n ceph-kvstore-tool bluestore-kv $osd_pth compact
        Quiet -n systemctl start ceph-osd@$1
        Quiet -n ceph_leave_maintenance
    else
        echo "$osd_pth not found on $(hostname)"
    fi
}

ceph_force_create_pg()
{
    local state=$1
    local lost=$2

    readarray pg_array <<<"$($CEPH pg dump_stuck inactive unclean stale undersized degraded 2>/dev/null | grep $state | awk '{print $1}' | sort | uniq)"
    declare -p pg_array > /dev/null
    for pg in "${pg_array[@]}" ; do
        if [ -n "$pg" ] ; then
            $CEPH osd force-create-pg $pg --yes-i-really-mean-it
            if [ "$lost" == "lost" ] ; then
                $CEPH pg $pg mark_unfound_lost delete
            fi
        fi
    done
}

ceph_force_create_unhealth_pg()
{
    local lost=$1

    readarray state_array <<<"$($CEPH -s -f json | jq -r .pgmap.pgs_by_state[].state_name | egrep -v "^active\+clean$")"
    declare -p state_array > /dev/null
    for obj in "${state_array[@]}" ; do
        local state=$(echo $obj | tr -d '\n')
        if [ -n "$state" ] ; then
            Quiet -n ceph_force_create_pg $state $lost
        fi
    done
}

# Pin this mgr's dashboard listener to its own address.
# Browsers reach the dashboard only through haproxy (/ceph/ on every control, and haproxy-ha's
# VIP:7443 in HA), which forwards to that address. The module rebinds only when it restarts,
# and only the active mgr listens, so it restarts only when this node is listening somewhere
# else; the dashboard has no restart command, so it is disabled and enabled.
ceph_dashboard_bind()
{
    local addr=$1
    local host=$2
    local port=$3

    $CEPH config set mgr.$host mgr/dashboard/server_addr $addr || return 1
    Quiet -n $CEPH config rm mgr mgr/dashboard/server_addr

    local cur=$(ss -Htln "sport = :$port" | awk '{print $4}' | head -1)
    if [ -n "$cur" ] && [ "$cur" != "$addr:$port" ] ; then
        $CEPH mgr module disable dashboard
        $CEPH mgr module enable dashboard
    fi
}

ceph_mgr_module_enable()
{
    local module=$1
    local timeout=${2:-2}

    for i in 1 2 3 4 5 ; do ! $CEPH mgr module ls >/dev/null 2>&1 || break ; done

    local i=0
    while [ $i -lt $timeout ] ; do
        local ready=$($CEPH mgr dump | jq -r .available | tr -d '\n')
        if [ "$ready" == "true" ] ; then
            if ! $CEPH mgr module ls -f json | jq -r .enabled_modules[] | grep -q $module ; then
                Quiet -n $CEPH mgr module enable $module
            else
                break
            fi
        fi
        sleep 1
        i=$(expr $i + 1)
    done
}

ceph_mon_msgr2_enable()
{
    local timeout=${1:-60}

    # a joining mon enters the monmap v1-only; wait for it to reach quorum
    local i=0
    while [ $i -lt $timeout ] ; do
        timeout 10 $CEPH quorum_status -f json 2>/dev/null | jq -e --arg h "$HOSTNAME" '.quorum_names | index($h)' >/dev/null && break
        sleep 10
        i=$(expr $i + 1)
    done

    i=0
    while [ $i -lt $timeout ] ; do
        Quiet -n $CEPH mon enable-msgr2
        timeout 10 $CEPH mon dump 2>/dev/null | grep -E "^[0-9]+: " | grep -qv "v2:" || break
        sleep 10
        i=$(expr $i + 1)
    done

    # ceph 19.2.7's health monitor proposes only when its stored leader checks change, and the
    # health it reports can hold a MON_MSGR2_NOT_ENABLED raised while a mon was still v1-only
    # when the stored checks never did. Once every mon has a v2 address nothing rewrites that,
    # so the warning outlives its cause. Any health proposal re-evaluates it: mute and unmute.
    timeout 10 $CEPH mon dump 2>/dev/null | grep -E "^[0-9]+: " | grep -qv "v2:" && return 0
    if timeout 10 $CEPH health detail -f json 2>/dev/null | jq -e '.checks.MON_MSGR2_NOT_ENABLED.muted == false' >/dev/null ; then
        Quiet -n $CEPH health mute MON_MSGR2_NOT_ENABLED
        Quiet -n $CEPH health unmute MON_MSGR2_NOT_ENABLED
    fi
}

ceph_basic_config_gen()
{
    local conf=$1
    local host=$2
    local pass=$3
    if [ -n "$host" -a -n "$pass" ] ; then
        local header=$(sshpass -p "$pass" ssh root@$host $CEPH config generate-minimal-conf &2>/dev/null)
    elif [ -n "$host" -a -z "$pass" ] ; then
        local sshcmd="ssh -o ConnectTimeout=10 -o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no"
        local header=$($sshcmd root@$host "$CEPH config generate-minimal-conf 2>/dev/null" 2>/dev/null)
    else
        local header=$($CEPH config generate-minimal-conf &2>/dev/null)
    fi
    echo "$header" > $conf
    echo "        rbd concurrent management ops = 20" >> $conf
    echo "        auth cluster required = none" >> $conf
    echo "        auth service required = none" >> $conf
    echo "        auth client required = none" >> $conf
}

# ceph_dashboard_init <public host>
ceph_dashboard_init()
{
    local shareId=$1
    local name=dashboard
    # serves the browser-facing certificate, although browsers reach the dashboard only
    # through haproxy's /ceph/, which does not verify it
    local certs=$(public_cert_dir)

    Quiet $CEPH -s || return 0

    Quiet -n $CEPH dashboard set-ssl-certificate -i $certs/server.cert
    Quiet -n $CEPH dashboard set-ssl-certificate-key -i $certs/server.key
    Quiet -n $CEPH dashboard set-iscsi-api-ssl-verification false
    Quiet -n $CEPH dashboard set-rgw-api-ssl-verify false
    Quiet -n $CEPH dashboard set-grafana-api-ssl-verify false
    Quiet -n $CEPH dashboard set-grafana-api-url https://$shareId/grafana
    if ! timeout 5 radosgw-admin user list | jq -r .[] | grep -q $name ; then
        local info=$(timeout 5 radosgw-admin user create --uid=$name --display-name=$name --system)
        echo "$(echo $info | jq -r .keys[0].access_key)" > /tmp/ceph_rgw_access_key
        echo "$(echo $info | jq -r .keys[0].secret_key)" > /tmp/ceph_rgw_secret_key
        Quiet -n $CEPH dashboard set-rgw-api-access-key -i /tmp/ceph_rgw_access_key
        Quiet -n $CEPH dashboard set-rgw-api-secret-key -i /tmp/ceph_rgw_secret_key
    fi
    Quiet -n $CEPH dashboard set-pwd-policy-enabled false
    echo "admin" > /tmp/ceph_admin_pass
    Quiet -n $CEPH dashboard ac-user-create admin -i /tmp/ceph_admin_pass administrator
    rm -f /tmp/ceph_ceph_admin_pass /tmp/ceph_rgw_access_key /tmp/ceph_rgw_secret_key
    Quiet -n $CEPH dashboard feature disable nfs
    Quiet -n $CEPH dashboard feature disable iscsi
}

ceph_dashboard_iscsi_gw_add()
{
    local addr=$1
    local password=$2

    if ! $CEPH dashboard iscsi-gateway-list | jq .gateways | jq -r 'keys[]' | grep -q $HOSTNAME ; then
        local gw_cfg=$(mktemp /tmp/iscsigw.XXXX)
        echo "http://admin:$password@$addr:5010" >$gw_cfg
        Quiet -n $CEPH dashboard iscsi-gateway-add -i $gw_cfg
        rm -f $gw_cfg
    fi
}

ceph_dashboard_iscsi_gw_rm()
{
    if $CEPH dashboard iscsi-gateway-list | jq .gateways | jq -r 'keys[]' | grep -q $HOSTNAME ; then
        Quiet -n $CEPH dashboard iscsi-gateway-rm $HOSTNAME
    fi
}

# ceph_dashboard_idp_config <public host> [tries]
# The SAML SP is registered on haproxy's /ceph/ (https://<public host>/ceph, port 443), where
# browsers and the COS UI shortcut reach the dashboard; the dashboard appends its url_prefix to
# the base URL it is given. The entityID must match exactly, so an SP still registered on :7443
# (an upgraded cluster) is set up again, and the next pass moves the Keycloak client with it.
ceph_dashboard_idp_config()
{
    local shared_id=$1
    local timeout=${2:-2}
    local i=0
    local sp=https://$shared_id/ceph/auth/saml2

    Quiet $CEPH -s || return 0

    while [ $i -lt $timeout ] ; do
        if ! curl -k $sp/metadata 2>/dev/null | grep -qF "entityID=\"$sp/metadata\"" ; then
            # Quiet: on success the command prints its whole SAML settings, the SP's private key
            # included; a failure still shows ceph's error
            Quiet $CEPH dashboard sso setup saml2 \
                  https://$shared_id \
                  /etc/keycloak/saml-metadata.xml \
                  username \
                  https://$shared_id:10443/auth/realms/master \
                  /var/www/certs/server.cert /var/www/certs/server.key
            Quiet -n $CEPH dashboard sso enable saml2
        else
            curl -k $sp/metadata | xmllint --format - > /etc/keycloak/ceph_dashboard_sp_metadata.xml
            # WHY?! run twice to make configure default client scope work
            Quiet -n $TERRAFORM_CUBE apply \
                -auto-approve -target=module.keycloak_ceph_dashboard \
                -var "cube_controller=${shared_id}" \
                "-var-file=${TERRAFORM_VAR_FILE_KEYCLOAK_ADMIN_PASSWORD}"
            Quiet -n $TERRAFORM_CUBE apply \
                -auto-approve -target=module.keycloak_ceph_dashboard \
                -var "cube_controller=${shared_id}" \
                "-var-file=${TERRAFORM_VAR_FILE_KEYCLOAK_ADMIN_PASSWORD}"
            break
        fi
        sleep 1
        i=$(expr $i + 1)
    done
}

CEPHFS_DEFERRED_MARKER=${CEPHFS_DEFERRED_MARKER:-/run/cube_cephfs_deferred}
CEPHFS_DEFER_GRACE=${CEPHFS_DEFER_GRACE:-60}

# 0 when OSDs are down (up < in) or PGs are inactive; 1 when healthy or unknown
ceph_storage_degraded()
{
    local s
    s=$($CEPH status -f json 2>/dev/null) || return 1
    echo "$s" | jq -e '(.osdmap.num_up_osds < .osdmap.num_in_osds) or
        ([.pgmap.pgs_by_state[]? | select(.state_name | test("(^|\\+)active(\\+|$)") | not) | .count] | add // 0) > 0' >/dev/null 2>&1
}

# --defer: give up early (rc 2, marker set) when storage stays degraded, for
# ceph_cephfs_deferred_bringup to finish once the peers' OSDs are up
ceph_mount_cephfs()
{
    local defer=0
    [ "${1:-}" = "--defer" ] && defer=1
    # derive the cephfs secretfile from the migrated admin keyring when PPU
    # migration made config skip client setup (else the mount fails)
    if [ ! -s /etc/ceph/admin.key ] && [ -s /etc/ceph/ceph.client.admin.keyring ] ; then
        ceph-authtool -p /etc/ceph/ceph.client.admin.keyring > /etc/ceph/admin.key 2>/dev/null && chmod 0600 /etc/ceph/admin.key
    fi
    # bounded: on a hung mount mountpoint's stat waits until killed, and a second
    # mount on top of it cannot help
    timeout -k 5 $SRVSTO mountpoint -q $CEPHFS_STORE_DIR
    case $? in
        0) return 0 ;;
        124|137) log_error "ceph_mount_cephfs: $CEPHFS_STORE_DIR is mounted but not answering on $(hostname)" ; return 1 ;;
    esac
    # A cold PPU boot races ahead of the cluster reforming; wait (bounded) for
    # ceph + a serviceable MDS before mounting, then retry and verify.
    local _start=$SECONDS _deadline=$((SECONDS + 300)) i
    while [ $SECONDS -lt $_deadline ] ; do
        $CEPH -s >/dev/null 2>&1 && $CEPH mds stat 2>/dev/null | grep -q up:active && break
        if [ $defer -eq 1 ] && [ $((SECONDS - _start)) -ge $CEPHFS_DEFER_GRACE ] && ceph_storage_degraded ; then
            log_warning "ceph_mount_cephfs: storage degraded (OSDs down/PGs inactive), deferring cephfs mount on $(hostname)"
            touch $CEPHFS_DEFERRED_MARKER
            return 2
        fi
        sleep 5
    done
    for i in {1..6} ; do
        mountpoint -q $CEPHFS_STORE_DIR && return 0
        # recover_session=clean: an MDS-evicted client reconnects cleanly instead
        # of EACCES-ing every op until remount (see PR for the eviction scenario).
        timeout $SRVSTO mount -t ceph :/ $CEPHFS_STORE_DIR -o name=admin,secretfile=/etc/ceph/admin.key,recover_session=clean >/dev/null 2>&1
        mountpoint -q $CEPHFS_STORE_DIR && return 0
        sleep 10
    done
    log_error "ceph_mount_cephfs: cephfs not mounted after retries on $(hostname)"
    # no mon quorum skips the degraded test above; leave the retry to the deferred bring-up
    [ $defer -eq 1 ] && { touch $CEPHFS_DEFERRED_MARKER ; return 2 ; }
    return 1
}

# Finish a mount ceph_mount_cephfs --defer gave up on: mount, then start what
# MountCephfsStore starts after it. No-op unless this node deferred.
ceph_cephfs_deferred_bringup()
{
    [ -e $CEPHFS_DEFERRED_MARKER ] || return 0
    ceph_mount_cephfs || return 1
    rm -f $CEPHFS_DEFERRED_MARKER
    log_info "ceph_cephfs_deferred_bringup: cephfs mounted on $(hostname), starting dependents"
    Quiet -n systemctl start ceph-umountfs
    # nfs-ganesha is configured on control nodes only (#2519), as in MountCephfsStore
    is_control_node || return 0
    ceph_ganesha_grace_join || log_error "ceph_cephfs_deferred_bringup: $(hostname) not in the ganesha grace DB"
    Quiet -n systemctl start nfs-ganesha
    return 0
}

ceph_node_group_list()
{
    if $CEPH -s >/dev/null ; then
        for bucket in $($CEPH osd tree | grep root | awk '{print $4}') ; do
            printf %.1s ={1..60} $'\n'
            printf "%.60s\n" "GROUP: $bucket"

            $CEPH osd tree-from $bucket
        done
    fi
}

ceph_create_node_group()
{
    if [ $# -lt 2 ] ; then
        echo "Usage: $0 group node(host) [<node2(host2)...>]"
        Quiet -n ceph_node_group_list
        exit 1
    fi

    local group=$1
    shift 1

    if [ "$group" = "default" ] ; then
        local pool=$BUILTIN_BACKPOOL
        local cpool=$BUILTIN_CACHEPOOL
        local rule=replicated_rule
    else
        local pool=${group}-pool
        local cpool=${group}-cache
        local rule=${group}
    fi

    local b_size=$($CEPH osd pool get $BUILTIN_BACKPOOL size | awk '{print $2}' | tr -d '\n')
    local c_size=$($CEPH osd pool get $BUILTIN_CACHEPOOL size | awk '{print $2}' | tr -d '\n')
    local node_in_dft=$($CEPH osd crush ls default | sort | uniq)
    local node_in_dft_cnt=$($CEPH osd crush ls default | sort | uniq | wc -l)
    for o in $node_in_dft ; do
        for p in $* ; do
            if [ "x$o" = "x$p" ] ; then
                ((node_in_dft_cnt--))
                break
            fi
        done
    done
    if [ ${node_in_dft_cnt:-0} -lt ${b_size:-1} ] ; then
        echo "WARNING OF MISCONFIGURATIONS: num of remaining nodes($node_in_dft_cnt) in default group CANNOT be fewer than $b_size"
        Quiet -n ceph_node_group_list
        exit 1
    fi

    if ! ($CEPH osd pool ls | grep -q $pool) ; then
        Quiet -n ceph_create_pool $pool rbd
        Quiet -n ceph_create_pool $cpool rbd
    fi

    if ! ($CEPH osd tree | grep root | grep -q $group) ; then
        Quiet -n $CEPH osd crush add-bucket $group root
    fi

    for N in $* ; do
        Quiet -n $CEPH osd crush move $N root=$group
    done

    local host_num=$($CEPH osd crush ls $group | sort | uniq | wc -l)
    if [ $b_size -gt $host_num ] ; then
        b_size=$host_num
        c_size=$(expr $b_size - 1)
    fi

    # set pool/cache size to the same as $BUILTIN_BACKPOOL/$BUILTIN_CACHEPOOL which were determined at set_ready
    Quiet -n ceph_adjust_pool_size "$pool" $b_size
    Quiet -n ceph_adjust_pool_size "$cpool" $c_size

    if ! ($CEPH osd crush rule list | grep -q $rule) ; then
        Quiet -n $CEPH osd crush rule create-replicated $rule $group host
    fi

    if ! ($CEPH osd pool get $pool crush_rule | grep -q "$rule") ; then
        Quiet -n $CEPH osd pool set $pool crush_rule $rule
        Quiet -n $CEPH osd pool set $cpool crush_rule $rule
    fi
    Quiet -n $CEPH osd pool get $pool crush_rule

    Quiet -n $HEX_SDK os_volume_type_create $group $pool

    cmd -s "hex_config restart_ceph_osd"
    cmd -c "hex_config reconfig_cinder"
    cmd -c "hex_config restart_cinder"

    # Make another attempt to ensure osds are up
    readarray node_array <<<"$(/usr/sbin/cubectl node list -r storage -j | jq -r .[].hostname | sort)"
    for node_entry in "${node_array[@]}" ; do
        local node=$(echo $node_entry | head -c -1)
        ssh root@$node "systemctl is-active ceph-osd@* --quiet" || ssh root@$node "hex_config restart_ceph_osd"
    done
    # It can happen that openstack-cinder-volume stops after hex_config reconfig_cinder
    Quiet -n $OPENSTACK volume service set --enable cube@${pool} cinder-volume
    Quiet -n $HEX_CLI -c cluster check_repair HaCluster
}

ceph_remove_node_group()
{
    if [ $# != 1 ] ; then
        echo "Usage: $0 Group"
        ceph_node_group_list
        exit 1
    fi

    local group=$1
    if [ "$group" = "default" ] ; then
        echo "Waring: $group is a must-have bucket by system" && exit 1
    else
        local pool=${group}-pool
        local cpool=${group}-cache
        local rule=${group}
    fi

    # Before deleting pools, try to free up volumes in use
    for vid in $($OPENSTACK volume list --all-projects --long --format value -c ID -c Name -c Status | grep $group | grep "in-use" | cut -d' ' -f1) ; do
        for SID in $($OPENSTACK server list --long --format value -c ID) ; do
            if $OPENSTACK server show $SID | grep "$vid" ; then
                Quiet -n $OPENSTACK server remove volume $SID $vid || $OPENSTACK server delete $SID
            fi
        done
    done
    $OPENSTACK volume list --all-projects --long --format value  -c ID -c Type 2>/dev/null | grep $group | cut -d' ' -f1 | xargs -i $OPENSTACK volume delete --force {} || true

    if [ "$(ceph_osd_test_cache $pool)" == "on" ] ; then
        Quiet -n ceph_osd_disable_cache $pool
    fi

    if ($CEPH osd pool ls | grep -q $pool) ; then
        Quiet -n $CEPH osd pool delete $pool $pool --yes-i-really-really-mean-it
        Quiet -n $CEPH osd pool delete $cpool $cpool --yes-i-really-really-mean-it
    fi

    for N in $($CEPH osd crush ls $group) ; do
        Quiet -n $CEPH osd crush move $N root=default
    done

    if ($CEPH osd crush rule list | grep -q "^$rule$") ; then
        Quiet -n $CEPH osd crush rule rm $rule
    fi

    if ($CEPH osd tree | grep root | grep -q "$group") ; then
        Quiet -n $CEPH osd crush rm $group
    fi

    Quiet -n $OPENSTACK volume type delete $group

    cmd -s "hex_config restart_ceph_osd"
    cmd -c "hex_config reconfig_cinder"
    cmd -c "hex_config restart_cinder"

    Quiet -n $OPENSTACK volume service set --disable cube@$pool cinder-volume
    Quiet -n cinder-manage service remove cinder-volume cube@$pool
    # It can happen that openstack-cinder-volume stops after hex_config reconfig_cinder
    Quiet -n hex_cli -c cluster check_repair HaCluster

    # Make another attempt to ensure osds are up
    for node in ${CUBE_NODE_STORAGE_HOSTNAMES[@]} ; do
        ssh root@$node "systemctl is-active ceph-osd@* --quiet" || ssh root@$node "hex_config restart_ceph_osd"
    done
}

ceph_create_group_ssdpool()
{
    local group=${1:-default}

    if [ "$group" = "default" ] ; then
        local pool=${BUILTIN_BACKPOOL}-ssd
        local bpool=$BUILTIN_BACKPOOL
        local rule=rule-ssd
        local vtype=CubeStorage-ssd
    else
        local pool=${group}-ssd
        local bpool=${group}-pool
        local rule=${group}-ssd
        local vtype=${group}-ssd
    fi

    if ! ($CEPH osd crush rule list | grep -q "^$rule_ssd$") ; then
        $CEPH osd crush rule create-replicated $rule $group host ssd || return 1
    fi

    Quiet -n ceph_create_pool $pool rbd

    # RF comes from the base pool this tier was carved from. A cache pool is
    # sized one replica below its base pool (ceph_create_node_group), so taking
    # the RF from there left the tiered pool a replica short of the volumes it
    # serves.
    local b_size=$($CEPH osd pool get $bpool size | awk '{print $2}' | tr -d '\n')
    Quiet -n ceph_adjust_pool_size "$pool" $b_size
    $CEPH osd pool set $pool crush_rule $rule
    Quiet -n $HEX_SDK os_volume_type_create $vtype $pool

    cmd -c "hex_config reconfig_cinder"
    cmd -c "hex_config restart_cinder"
    # It can happen that openstack-cinder-volume stops after hex_config reconfig_cinder
    Quiet -n $OPENSTACK volume service set --enable cube@${pool} cinder-volume
    Quiet hex_cli -c cluster check_repair HaCluster 2>/dev/null
}

ceph_remove_group_ssdpool()
{
    local group=${1:-default}

    if [ "$group" = "default" ] ; then
        local pool=${BUILTIN_BACKPOOL}-ssd
        local vtype=CubeStorage-ssd
        # rule-ssd is shared with the cache tiering path, so it is never removed
        # here -- see the note at the end of ceph_osd_disable_cache.
        local rule=
    else
        local pool=${group}-ssd
        local vtype=${group}-ssd
        local rule=${group}-ssd
    fi

    Quiet -n $OPENSTACK volume type delete $vtype
    for i in {1..15} ; do
        $OPENSTACK volume type list --long --format value -c Name | grep -q "^$vtype$" || break
    done

    if $OPENSTACK volume type list --long --format value -c Name | grep -q "^$vtype$" ; then
        echo "Error: Volume type $vtype was not deleted possibly due to existing volumes. " && return 1
    else
        if ($CEPH osd pool ls | grep -q "^$pool$") ; then
            Quiet -n $CEPH osd pool delete $pool $pool --yes-i-really-really-mean-it
        fi
        # the per-group rule goes with the pool it was made for, but it is not
        # this pool's alone: ceph_osd_create_cache builds the very same
        # <group>-ssd rule and binds <group>-cache to it, so it only goes once
        # no pool is left using it. After the pool delete, because CRUSH
        # refuses to remove a rule that is still in use.
        if [ -n "$rule" ] && ($CEPH osd crush rule ls | grep -q "^$rule$") ; then
            local pools_json=$($CEPH osd pool ls detail -f json 2>/dev/null)
            # 'numbers' keeps rule_id 0 (a valid id) and drops a null
            local rule_id=$($CEPH osd crush rule dump $rule -f json 2>/dev/null | jq -r '.rule_id | numbers')
            if [ -z "$rule_id" ] || ! (echo "$pools_json" | jq -e 'length > 0' >/dev/null 2>&1) ; then
                # keep it rather than act on an answer we did not get
                echo "Warning: cannot tell whether crush rule $rule is still in use, leaving it in place"
            else
                local rule_users=$(echo "$pools_json" | jq -r --argjson rid "$rule_id" '[ .[] | select(.crush_rule == $rid) | .pool_name ] | join(" ")')
                if [ -n "$rule_users" ] ; then
                    echo "Keeping crush rule $rule: still used by $rule_users"
                else
                    Quiet -n $CEPH osd crush rule rm $rule
                fi
            fi
        fi
        cmd -c "hex_config reconfig_cinder"
        cmd -c "hex_config restart_cinder"
        # It can happen that openstack-cinder-volume stops after hex_config reconfig_cinder
        Quiet -n $HEX_CLI -c cluster check_repair HaCluster

    fi

    Quiet -n $OPENSTACK volume service set --disable cube@$pool cinder-volume
    Quiet -n cinder-manage service remove cinder-volume cube@$pool
}

# Restart one local OSD in the background: compact online, stop, compact offline,
# start. Records the chain's pid in CEPH_OSD_RESTART_PIDS[id].
# params:
# $1: osd id
# $2: --no-online-compact to skip the online compaction, for an OSD already stopped
_ceph_osd_restart_chain()
{
    local id=$1
    local osd_pth="/var/lib/ceph/osd/ceph-$id"
    [ -e $osd_pth ] || return 0
    local online=1
    [ "${2:-}" != "--no-online-compact" ] || online=0
    ( [ $online -eq 0 ] || $CEPH tell osd.$id compact || true ; \
      systemctl stop ceph-osd@$id ; \
      ceph-kvstore-tool bluestore-kv $osd_pth compact || \
          log_warning "ceph_osd_restart: osd.$id kvstore compact failed, starting it anyway" ; \
      systemctl start ceph-osd@$id ) >/dev/null 2>&1 &
    CEPH_OSD_RESTART_PIDS[$id]=$!
}

ceph_osd_restart()
{
    local osd_ids=${*:-$($CEPH osd tree-from $(hostname) -f json 2>/dev/null | jq .nodes[0].children[] | sort -n)}
    Quiet -n ceph-volume lvm activate --all
    for id in $osd_ids ; do
        _ceph_osd_restart_chain $id
    done
}

# Restart a batch of local OSDs together and wait until every one of them has
# finished starting, so the caller can size and start the next batch on top of a
# settled one. An OSD has finished when it has either
#   - booted: its new process answers the admin socket "status", which the OSD
#     registers only after mounting its store, loading its PGs and authenticating
#     with the mon; or
#   - exited: the process its restart started is gone, which ends that start
#     attempt (systemd retries it on its own schedule).
# There is no timer: every start attempt ends one way or the other. LVM OSDs must
# already be activated (ceph_osd_activate_lvms --no-systemd); this does not
# activate anything, so only the given OSDs start.
# The chain skips its online compaction: the OSDs come here stopped by
# ceph_osd_remount --no-start, which compacted each running one online before
# stopping it, and the offline compaction before the start covers the rest. Asking
# a stopped OSD to compact only waits out $CEPH's 10s timeout.
# Returns 1 when any OSD exited instead of booting or had no data directory.
# params:
# $1..: osd ids
ceph_osd_restart_wait()
{
    local ids="$*"
    [ -n "$ids" ] || return 0

    # _ceph_osd_restart_chain records each chain here (bash locals are visible to callees)
    local -a CEPH_OSD_RESTART_PIDS=()
    local -a started=()
    local id pending= rc=0
    for id in $ids ; do
        _ceph_osd_restart_chain $id --no-online-compact
        if [ -n "${CEPH_OSD_RESTART_PIDS[$id]:-}" ] ; then
            pending+=" $id"
        else
            log_warning "ceph_osd_restart_wait: osd.$id has no data directory, not started"
            rc=1
        fi
    done

    while [ -n "$pending" ] ; do
        local left=
        for id in $pending ; do
            # still compacting, stopping or starting
            if kill -0 ${CEPH_OSD_RESTART_PIDS[$id]} 2>/dev/null ; then
                left+=" $id"
                continue
            fi
            # the process this restart started; 0 when systemctl start failed
            [ -n "${started[$id]:-}" ] || started[$id]=$(systemctl show -p MainPID --value ceph-osd@$id)
            if timeout -k 5 10 ceph daemon osd.$id status >/dev/null 2>&1 ; then
                continue
            fi
            if [ "${started[$id]}" = "0" ] || [ "$(systemctl show -p MainPID --value ceph-osd@$id)" != "${started[$id]}" ] ; then
                log_error "ceph_osd_restart_wait: osd.$id exited before it came up"
                rc=1
                continue
            fi
            left+=" $id"
        done
        pending=$left
        [ -z "$pending" ] || sleep 2
    done
    return $rc
}

ceph_osd_compact()
{
    if $CEPH -s >/dev/null ; then
        hn=$(hostname)
        [ "$VERBOSE" != "1" ] || $CEPH osd df tree $hn 2>/dev/null || true
        # Bound each compact: during a full-cluster powercycle the local OSDs are
        # not up while the mon still lists them, and an unbounded `ceph tell`
        # blocks forever, wedging this node's bootstrap.
        $CEPH osd tree-from $hn -f json 2>/dev/null | jq .nodes[0].children[] | sort -n \
            | xargs -i timeout -k 5 60 ceph tell osd.{} compact
        [ "$VERBOSE" != "1" ] || $CEPH osd df tree $hn 2>/dev/null || true
    fi
}

ceph_osd_host_set()
{
    local host=${1:-$(hostname)}
    local status=$2
    local osd_ids=$($CEPH osd tree-from $host -f json 2>/dev/null | jq .nodes[0].children[] | sort -n)

    for id in $osd_ids ; do
        Quiet -n $CEPH osd $status $id
    done
}

ceph_osd_fix_fsid()
{
    local id=$1
    local osd_pth="/var/lib/ceph/osd/ceph-$id"

    if [ -e $osd_pth ] ; then
        if ! ceph-bluestore-tool bluefs-stats --path $osd_pth >/dev/null 2>&1 ; then
            uuidgen > $osd_pth/fsid
            local new_fsid=$(ceph-bluestore-tool bluefs-stats --path $osd_pth 2>&1 | grep -o "fsid.*" | awk '{print $2}')
            echo $new_fsid > $osd_pth/fsid
            chown ceph:ceph $osd_pth/fsid
        fi
    fi
}

# config_ceph's commit, including every boot, rebuilds /etc/ceph/*-site.conf
# from these tunings and deletes the site configs otherwise (#439). The peer
# secret is set but left empty: the peer config is then fetched over the ssh key
# site pair set up. It cannot be omitted: config_ceph reads peer.N.secret by the
# same index as peer.N.name and aborts the commit when it is missing.
_ceph_mirror_tuning_apply()
{
    [ $# -eq 0 ] || [ $# -eq 3 ] || return 1
    local input_dir
    input_dir=$(MakeTempDir) || return 1
    [ -n "$input_dir" ] || return 1
    mkdir -p "$input_dir/tuning" || return 1
    local policy_file="$input_dir/tuning/tuning1_0.yml"
    cp -f "$POLICY_DIR/tuning/tuning1_0.yml" "$policy_file" || return 1

    local pattern='^ceph\.mirror\.(enabled|name|peer\.[0-9]+\.(name|ipaddr|secret))$'
    if [ $# -eq 0 ] ; then
        local count
        count=$(yq "[.tunings[] | select(.name | test(\"$pattern\"))] | length" "$policy_file") || return 1
        [ "$count" != "0" ] || return 0
    fi
    yq -i "del(.tunings[] | select(.name | test(\"$pattern\")))" "$policy_file" || return 1
    if [ $# -eq 3 ] ; then
        N=$1 P=$2 V=$3 yq -i '.tunings += [
            {"enabled": true, "name": "ceph.mirror.enabled", "value": "true"},
            {"enabled": true, "name": "ceph.mirror.name", "value": strenv(N)},
            {"enabled": true, "name": "ceph.mirror.peer.1.name", "value": strenv(P)},
            {"enabled": true, "name": "ceph.mirror.peer.1.ipaddr", "value": strenv(V)},
            {"enabled": true, "name": "ceph.mirror.peer.1.secret", "value": ""}
        ]' "$policy_file" || return 1
    fi
    $HEX_CFG apply "$input_dir"
}

ceph_mirror_tuning_set()
{
    if [ -z "$1" ] || [ -z "$2" ] || [ -z "$3" ] ; then
        echo "Usage: $0 ceph_mirror_tuning_set self peer vip" >&2
        return 1
    fi
    _ceph_mirror_tuning_apply "$1" "$2" "$3"
}

ceph_mirror_tuning_clear()
{
    _ceph_mirror_tuning_apply
}

# $1: vip
# $2: pass
ceph_mirror_pair()
{
    local vip=$1
    local pass=$2

    local sshcmd="ssh -o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no"

    if [ -z "$vip" -o -z "$pass" ] ; then
        echo "Usage: $0 ceph_mirror_pair vip pass" && return 1
    fi

    Quiet sshpass -p "$pass" $sshcmd root@$vip "exit 0" || Error "Incorrect password to root@$vip"

    local self_id_rsa_pub=$(cat /root/.ssh/id_rsa.pub)
    local auth_keys=/root/.ssh/authorized_keys
    # not via Quiet: its eval breaks the quoted redirect
    sshpass -p "$pass" $sshcmd root@$vip "$HEX_SDK cmd -c \"echo $self_id_rsa_pub >>$auth_keys\"" >/dev/null 2>&1
    sshpass -p "$pass" $sshcmd root@$vip "$HEX_SDK cmd -c \"$HEX_SDK dedup_sshauthkey\"" >/dev/null 2>&1

    local peer_id_rsa_pub=$($sshcmd root@$vip cat /root/.ssh/id_rsa.pub 2>/dev/null)
    cmd -c "echo $peer_id_rsa_pub >> $auth_keys"
    cmd -c "$HEX_SDK dedup_sshauthkey"
    # own connection: check the key, not a reused password session
    $sshcmd -o ControlPath=none -o BatchMode=yes root@$vip "exit 0" || Error "ssh-key not exchanged"

    local self_vip=$(shared_ip)
    [ "$self_vip" != "non-HA" ] || self_vip=$(cat /etc/settings.cluster.json | jq -r ".[].ip.management")
    local self_ctlr=$(grep cubesys.controller $SETTINGS_TXT | cut -d"=" -f2 | xargs 2>/dev/null)-$self_vip
    if [ -z "$(echo $self_ctlr | cut -d"-" -f1)" ] ; then
        self_ctlr=$(hostname)${self_ctlr}
    fi
    cmd -c "ln -sf /etc/ceph/ceph.conf /etc/ceph/${self_ctlr}-site.conf"
    cmd -c "systemctl enable ceph-rbd-mirror@${self_ctlr}-site.service"
    ceph_mirror_daemon_restart ${self_ctlr}-site

    local peer_ctlr=$($sshcmd root@$vip "grep cubesys.controller $SETTINGS_TXT | cut -d'=' -f2 | xargs" 2>/dev/null)-$vip
    if [ -z "$(echo $peer_ctlr | cut -d"-" -f1)" ] ; then
        peer_ctlr=$($sshcmd root@$vip hostname 2>/dev/null)${peer_ctlr}
    fi
    Quiet $sshcmd root@$vip $HEX_SDK cmd -c "ln -sf /etc/ceph/ceph.conf /etc/ceph/${peer_ctlr}-site.conf"
    Quiet $sshcmd root@$vip $HEX_SDK cmd -c "systemctl enable ceph-rbd-mirror@${peer_ctlr}-site.service"
    Quiet $sshcmd root@$vip $HEX_SDK ceph_mirror_daemon_restart ${peer_ctlr}-site

    Quiet rbd mirror pool enable glance-images image
    Quiet rbd mirror pool enable cinder-volumes image
    Quiet $sshcmd root@$vip rbd mirror pool enable glance-images image
    Quiet $sshcmd root@$vip rbd mirror pool enable cinder-volumes image

    ceph_mirror_pool_peer_set glance-images ${peer_ctlr}-site
    ceph_mirror_pool_peer_set cinder-volumes ${peer_ctlr}-site
    Quiet $sshcmd root@$vip "$HEX_SDK ceph_mirror_pool_peer_set glance-images ${self_ctlr}-site"
    Quiet $sshcmd root@$vip "$HEX_SDK ceph_mirror_pool_peer_set cinder-volumes ${self_ctlr}-site"

    ceph_basic_config_gen /etc/ceph/${peer_ctlr}-site.conf $vip
    Quiet cubectl node rsync -r control /etc/ceph/${peer_ctlr}-site.conf
    Quiet $sshcmd root@$vip "$HEX_SDK ceph_basic_config_gen /etc/ceph/${self_ctlr}-site.conf $self_vip"
    Quiet $sshcmd root@$vip "cubectl node rsync -r control /etc/ceph/${self_ctlr}-site.conf"

    local rc=0
    if ! ceph_mirror_tuning_set ${self_ctlr} ${peer_ctlr} $vip ; then
        echo "Error: failed to record the pairing on local site; it will not survive a reboot" >&2
        rc=1
    fi
    if ! $sshcmd root@$vip "$HEX_SDK ceph_mirror_tuning_set ${peer_ctlr} ${self_ctlr} $self_vip" ; then
        echo "Error: failed to record the pairing on root@$vip; it will not survive a reboot" >&2
        rc=1
    fi
    return $rc
}

ceph_mirror_unpair()
{
    local self_site=$(find /etc/ceph/ -type l -name *-site.conf | sed  -e "s;.*/;;" -e "s/.conf//")
    local peer_site=$(find /etc/ceph/ -type f -name *-site.conf | sed  -e "s;.*/;;" -e "s/.conf//")
    local peer_vip=$(ceph_mirror_peer_vip)
    local sshcmd="ssh -o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no"

    # ceph_mirror_disable deletes the peer's volume for each mirrored image, attached
    # servers included: run where an image is non-primary, it deletes the live copy
    if [ -n "$peer_vip" ] ; then
        local status rc img_name nonprimary=""
        status=$(timeout 15 rbd mirror pool status $BUILTIN_BACKPOOL --verbose --format json 2>/dev/null)
        rc=$?
        # 22: mirroring is not enabled on the pool, so there is nothing to delete
        if [ $rc -ne 0 ] && [ $rc -ne 22 ] ; then
            echo "Error: not unpairing: cannot list the mirrored volumes (rbd exit $rc), try again" >&2
            return 1
        fi
        for img_name in $(echo "$status" | jq -r '.images[]?.name' 2>/dev/null) ; do
            if [ "$(rbd info $BUILTIN_BACKPOOL/$img_name --format json 2>/dev/null | jq -r .mirroring.primary)" != "true" ] ; then
                nonprimary="$nonprimary $img_name"
            fi
        done
        if [ -n "$nonprimary" ] ; then
            echo "Error: not unpairing: these volumes are primary on $peer_vip and unpair here would delete them there:$nonprimary" >&2
            echo "Run site unpair on the site that is primary for every mirrored volume; promote first if neither is" >&2
            return 1
        fi
    fi

    ceph_mirror_disable >/dev/null 2>&1

    if [ "x$peer_vip" = "x" ] ; then
        ceph_mirror_tuning_clear >/dev/null 2>&1 || echo "Error: failed to clear the pairing tunings on local site" >&2
        echo "already unpaired" && exit 0
    fi

    Quiet -n $sshcmd root@$peer_vip "$HEX_SDK ceph_mirror_disable"

    # Do these 2nd time if necessary
    if [ -n "$(rbd mirror pool status $BUILTIN_BACKPOOL 2>/dev/null)" -o -n "$(rbd mirror pool status glance-images 2>/dev/null)" ] ; then
        Quiet -n ceph_mirror_disable
        Quiet -n $sshcmd root@$peer_vip "$HEX_SDK ceph_mirror_disable"
    fi

    # after the disables above: clearing runs a commit that deletes /etc/ceph/*-site.conf
    ceph_mirror_tuning_clear >/dev/null 2>&1 || echo "Error: failed to clear the pairing tunings on local site" >&2
    $sshcmd root@$peer_vip "$HEX_SDK ceph_mirror_tuning_clear" >/dev/null 2>&1 || echo "Error: failed to clear the pairing tunings on root@$peer_vip" >&2

    cmd -c "systemctl stop ceph-rbd-mirror@${self_site}.service"
    Quiet -n $sshcmd root@$peer_vip $HEX_SDK cmd -c "systemctl stop ceph-rbd-mirror@${peer_site}.service"

    cmd -c "rm -f /etc/ceph/${peer_site}.conf /etc/ceph/${self_site}.conf"
    Quiet -n $sshcmd root@$peer_vip $HEX_SDK cmd -c "rm -f /etc/ceph/${peer_site}.conf /etc/ceph/${self_site}.conf"

    local mirror_dir=/var/lib/ceph/rbd-mirror
    cmd -c rm -rf $mirror_dir
    Quiet -n $sshcmd root@$peer_vip $HEX_SDK cmd -c "rm -rf $mirror_dir"
}

ceph_mirror_restart()
{
    local self_site=$(find /etc/ceph/ -type l -name *-site.conf | sed  -e "s;.*/;;" -e "s/.conf//")
    local peer_site=$(find /etc/ceph/ -type f -name *-site.conf | sed  -e "s;.*/;;" -e "s/.conf//")
    local peer_vip=$(ceph_mirror_peer_vip)
    local sshcmd="ssh -o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no"

    ceph_mirror_daemon_restart $self_site
    Quiet -n $sshcmd root@${peer_vip:-emptyIp} "$HEX_SDK ceph_mirror_daemon_restart $peer_site"
}

ceph_fs_mds_init()
{
    $CEPH -s >/dev/null || Error "ceph quorum is not ready"
    Quiet -n ceph_mgr_module_enable stats
    if [ $(cubectl node list -r control | wc -l) -ge 3 ] ; then
        # Standby-replay stays off while the MDS tier is mixed-version, and this is
        # what keeps CephFS up through a major upgrade. A newer MDS advertises
        # incompat features the filesystem does not carry yet -- squid added 11
        # "minor log segments" and 12 "quiesce subvolumes" -- and the mon only lets
        # such a standby take a rank while the filesystem is upgradeable, which
        # FSMap::is_upgradeable() defines as allow_standby_replay off. With it on,
        # the moment the last old-release MDS gives up rank 0 no standby is allowed
        # to take it, and the filesystem stays offline -- /mnt/cephfs, and the
        # roll's own state under it, with it. Seen rolling accept-3cc from reef to
        # squid: "cephfs:0/1 3 up:standby, 1 failed", HEALTH_ERR MDS_ALL_DOWN, until
        # standby-replay was turned off by hand and a squid MDS took the rank within
        # seconds. Ceph's own upgrade procedure turns it off for the same reason.
        # Every commit re-evaluates this, so the last node into the new release
        # turns standby-replay back on.
        if ceph_mds_tier_mixed ; then
            Quiet -n $CEPH fs set cephfs allow_standby_replay false
        else
            Quiet -n $CEPH fs set cephfs allow_standby_replay true
        fi
        Quiet -n $CEPH fs set cephfs session_timeout 30
        Quiet -n $CEPH fs set cephfs session_autoclose 30
        # Every probe in the reorder goes through the mgr, which on a cold boot
        # is often not serving yet -- waiting for it inline cost 389s of one
        # boot with every commit worker idle behind it. Run it detached so the
        # commit is not blocked and the placement still happens: skipping it and
        # leaving it to the boot-end repair pass would never run on a
        # repair-opted-out cluster, where that pass is skipped entirely.
        setsid $HEX_SDK ceph_fs_mds_reorder_when_ready </dev/null >/dev/null 2>&1 &
    fi
}

# Wait (bounded) for a serving mgr, then reorder MDS placement. Detached from
# the ceph commit by ceph_fs_mds_init -- never call this inline.
ceph_fs_mds_reorder_when_ready()
{
    local deadline=$(( SECONDS + ${CEPH_MGR_READY_TIMEOUT:-900} ))
    while [ $SECONDS -lt $deadline ] ; do
        if [ "x$($CEPH mgr dump -f json 2>/dev/null | jq -r .available)" = "xtrue" ] ; then
            Quiet -n ceph_fs_mds_reorder
            return 0
        fi
        sleep 10
    done

    log_error "ceph_fs_mds_reorder_when_ready: mgr never became available on $(hostname); MDS placement left as-is"
    return 1
}

ceph_fs_mds_reorder()
{
    if [ ${#CUBE_NODE_CONTROL_HOSTNAMES[@]} -ge 3 ] ; then
        $CEPH -s >/dev/null || Error "ceph quorum is not ready"
        [ "x$($CEPH fs status -f json | jq -r '.mdsmap[] | select(.state == "standby-replay").name')" != "x" ] || return 0

        local mon_leader=$($CEPH mon stat -f json | jq -r ".leader")
        local mds_active=$($CEPH fs status -f json | jq -r '.mdsmap[] | select(.state == "active").name')
        local moderator=$(cubectl node list -j | jq -r '.[] | select(.role == "moderator").hostname')

        if [ "x$moderator" != "x" ] ; then
            if [ "x$moderator" = "x$mon_leader" ] ; then
                Quiet -n remote_run $moderator systemctl restart ceph-mon@$moderator
                sleep 15
                mon_leader=$($CEPH mon stat -f json | jq -r ".leader")
            fi
            Quiet -n $CEPH mds fail $moderator
            sleep 3
            mds_active=$($CEPH fs status -f json | jq -r '.mdsmap[] | select(.state == "active").name')
            for i in {1..5} ; do
                hot_standby=$($CEPH fs status -f json | jq -r '.mdsmap[] | select(.state == "standby-replay").name')
                if [ "x$hot_standby" != "x$moderator" ] ; then
                    Quiet -n $CEPH mds fail $hot_standby
                    sleep 3
                else
                    break
                fi
            done
        else
            for i in {1..5} ; do
                hot_standby=$($CEPH fs status -f json | jq -r '.mdsmap[] | select(.state == "standby-replay").name')
                if [ "x$hot_standby" = "x$mon_leader" ] ; then
                    Quiet -n $CEPH mds fail $hot_standby
                    sleep 3
                else
                    break
                fi
            done
        fi

        Quiet -n $CEPH mds fail $mds_active
    fi
}

GANESHA_CONF=${GANESHA_CONF:-/etc/ganesha/ganesha.conf}

# Make this node a member of the ganesha grace DB, idempotently. ganesha's
# rados_cluster backend exits fatally when its nodeid is not a member, so
# restarting the daemon cannot recover that state -- the membership must come
# back first. Registration at commit time is bounded and can expire silently on
# a node booting into a still-recovering cluster; this restores it.
ceph_ganesha_grace_join()
{
    local pool=$(awk -F'"' '/^[[:space:]]*pool[[:space:]]*=/{print $2; exit}' $GANESHA_CONF 2>/dev/null)
    pool=${pool:-cephfs_data}
    timeout 30 ganesha-rados-grace -p $pool dump 2>/dev/null | awk '{print $1}' | grep -qx "$HOSTNAME" && return 0
    Quiet -n timeout 60 ganesha-rados-grace -p $pool add $HOSTNAME
    timeout 30 ganesha-rados-grace -p $pool dump 2>/dev/null | awk '{print $1}' | grep -qx "$HOSTNAME"
}

ceph_nfs_ganesha()
{
    case $1 in
        enable)
            cmd -c "systemctl unmask nfs-ganesha"
            cmd -c "systemctl start nfs-ganesha"
            ;;
        disable)
            cmd -c "systemctl stop nfs-ganesha"
            cmd -c "systemctl mask nfs-ganesha"
            ;;
        *)
            echo "usage: ceph_nfs_ganesha enable|disable"
            ;;
    esac
}

ceph_pg_scrub()
{
    $CEPH health detail | grep 'not deep-scrubbed since' | awk '{print $2}' | while read pg ; do $CEPH pg deep-scrub $pg ; done
}

ceph_rbd_fsck()
{
    local svid=${1:-SERVER_ID}  # openstack server id
    local vlid=$($OPENSTACK server show $svid -f json | jq -r "(.volumes_attached // .attached_volumes)[0].id")
    [ "x$vlid" != "xnull" ] || vlid=$svid

    for p in $BUILTIN_BACKPOOL $BUILTIN_EPHEMERAL $(ceph osd pool ls | grep "[-]pool$") ; do
        disk=$(rbd ls -p $p | grep $vlid | grep -v "[.]config$" | head -1)
        if [ "x$disk" != "x" ] ; then
            rbd=$p/$disk
            break
        fi
    done
    if rbd info $rbd >/dev/null ; then
        local mounted_rbd=$(rbd map $rbd 2>/dev/null)
        [ ! -e ${mounted_rbd}p1 ] || fsck -y ${mounted_rbd}p1
        Quiet -n rbd unmap $mounted_rbd
    fi
}

ceph_osd_set_bucket_host()
{
    local bucket=${1:-ephemeral}

    if $CEPH osd tree | grep -q "host $bucket" ; then
        for H in $(cubectl node list -j | jq -r .[].hostname) ; do
            for O in $($HEX_SDK remote_run $H "$HEX_SDK ceph_osd_list | head -2") ; do
                Quiet -n ceph osd crush set $O 1.0 root=$bucket host=${bucket}_${H}
            done
        done
    fi
}

_ceph_osd_list()
{
    local osd_id=${1#osd.}
    local osd_ids=$osd_id
    local hw_ls=$(lshw -class disk -disable network -json 2>/dev/null)
    local blkdevs=$(lsblk -J | jq -r .blockdevices[])
    local lvm=$(ceph-volume lvm list --format json)
    local valid_output="overall-health self-assessment test result:"
    local smart_supported="device has SMART capability"
    local smart_unavailable="Unavailable - device lacks SMART capability"
    local chk_attrs="Reallocated_Sector_Ct "
    chk_attrs+="Reported_Uncorrect "
    chk_attrs+="Command_Timeout "
    chk_attrs+="Current_Pending_Sector "
    chk_attrs+="Offline_Uncorrect "
    chk_attrs+="CRC_Error_Count"

    for osd_id in $osd_ids ; do
        dev=$(ceph_get_dev_by_id $osd_id)
        parent_dev=/dev/$(echo $blkdevs | jq -r ". | select(.children[].name == \"${dev#/dev/}\").name" 2>/dev/null)
        [ "$parent_dev" != "/dev/" ] || parent_dev=$dev
        smart_flg="-a"
        smart_log=$(smartctl $smart_flg $parent_dev)
        sn=$($HEX_SDK ceph_get_sn_by_dev $parent_dev)
        state=ok
        remark=
        encrypted=$(echo $lvm | jq -r ".[][] | select(.devices[] == \"$parent_dev\").tags.\"ceph.encrypted\"")

        if [ "x$encrypted" = "x1" ] ; then
            luks_ver=$(cryptsetup luksDump $(echo $lvm | jq -r ".[][] | select(.devices[] == \"$parent_dev\").lv_path") | grep -i version | awk '{print $2}')
            remark="LUKS${luks_ver}-encrypted,"
        fi
        if echo $smart_log | grep -q -i 'megaraid,N' ; then
            selected_dev=$(echo $hw_ls | jq -r ".[] | select(.logicalname == \"${parent_dev}\")")
            selected_dev_id=$(echo $selected_dev | jq -r .id | cut -d":" -f2)
            smart_flg+=" -d megaraid,${selected_dev_id}"
            smart_log=$(smartctl $smart_flg $parent_dev)
        fi

        if [ "$VERBOSE" = "1" -a "$FORMAT" != "json" ] ; then
            [ "x$encrypted" != "x1" ] || cryptsetup luksDump $(echo $lvm | jq -r ".[][] | select(.devices[] == \"$parent_dev\").lv_path")
            if echo $smart_log | grep -i -P -o "$valid_output .*? " ; then
                smartctl $smart_flg $parent_dev | grep 'ID.*RAW_VALUE' -A 100 | egrep 'prefailure warning|^$' -m1 -B100
            else
                smartctl $smart_flg $parent_dev
            fi
            hdsentinel -dev $parent_dev 2>/dev/null | sed 1,4d | grep -v -i "No actions needed"
            Quiet -n $CEPH osd df osd.$osd_id 2>/dev/null
            printf "%8s %8s %16s %10s %18s %10s %6s %s\n" "OSD" "STATE" "HOST" "DEV" "SERIAL" "POWER_ON" "USE" "REMARK"
        fi
        if echo $smart_log | grep -q -i "$valid_output PASSED" ; then
            SMART_JSON=$(smartctl $smart_flg $parent_dev -json)
            if [ "x$(echo $SMART_JSON | jq -r .ata_smart_attributes.table)" != "xnull" ] ; then
                for chk in $chk_attrs ; do
                    val=$(echo $SMART_JSON | jq -r ".ata_smart_attributes.table[] | select(.name == \"${chk}\").raw.value")
                    if [ ${val:-0} -ne 0 ] ; then
                        remark+="${chk}:${val},"
                        state=warning
                    fi
                done
            fi
        elif echo $smart_log | grep -q -i "$valid_output" ; then
            remark="did not pass self-assessment test"
            state=fail
        elif echo $smart_log | grep -q -i "$smart_supported" ; then
            remark="SMART supported but no self-test results"
        elif echo $smart_log | grep -q -i "$smart_unavailable" ; then
            remark="SMART not supported"
        else
            state=$($CEPH osd tree down -f json | jq -r ".nodes[] | select(.name == \"${osd_id}\").status")
            [ "x$state" = "xdown" ] || state=unknown
            remark="$(echo $smart_log | grep -o -i 'device lacks SMART capability')"
        fi

        power_on=$(hdsentinel -dev $parent_dev | grep -i "power on time" | cut -d":" -f2 | cut -d "," -f1 | head -1 | xargs)
        use=$(ceph osd df tree osd.$osd_id -f json 2>/dev/null | jq -r .summary.average_utilization)
        if [ "x$FORMAT" = "xjson" ] ; then
            printf "{ "
            printf "\"osd\": \"%s\"," $osd_id
            printf "\"state\": \"%s\"," $state
            printf "\"host\": \"%s\"," ${HOSTNAME%,}
            printf "\"dev\": \"%s\"," ${dev#/dev/}
            printf "\"serial\": \"%s\"," ${sn%,}
            printf "\"poweron\": \"%s\"," "${power_on}"
            printf "\"remark\": \"%s\"" "${remark%,}"
            printf " }"
        else
            printf "%8s %8s %16s %10s %18s %10s %6s %s\n" $osd_id $state ${HOSTNAME%,} ${dev#/dev/} ${sn%,} "${power_on}" "${use%.*}%" "${remark%,}"
        fi
    done
}

ceph_osd_list()
{
    local osd_id=${1#osd.}
    local osd_ids=$osd_id
    local cnt=0
    if [ "x$osd_ids" = "x" ] ; then
        osd_ids=$($CEPH osd ls-tree $HOSTNAME 2>/dev/null)
    else
        $CEPH osd ls-tree $HOSTNAME 2>/dev/null | grep -q "^${osd_id}$" || osd_ids=$(ceph_get_ids_by_dev $osd_id)
    fi

    if [ "x$FORMAT" = "xjson" ] ; then
        printf "[ "
    fi

    local logpth=/tmp/${FUNCNAME[0]}.$$
    mkdir $logpth

    for osdid in $osd_ids ; do
        ( _ceph_osd_list $osdid > ${logpth}/osd_${osdid}.${FUNCNAME[0]} ) &
        osd_list_pids[$osdid]=$!
    done
    for osdid in ${!osd_list_pids[@]} ; do
        wait ${osd_list_pids[$osdid]}
    done
    for osdid in ${!osd_list_pids[@]} ; do
        # separate here: the outputs are read in id order, not in the order the jobs started
        [ "x$FORMAT" != "xjson" ] || [ $cnt -eq 0 ] || printf ","
        cat ${logpth}/osd_${osdid}.${FUNCNAME[0]}
        ((cnt++))
    done
    if [ "x$FORMAT" = "xjson" ] ; then
        printf " ]\n"
    fi
    rm -rf $logpth
}

# Fail the active mgr off <host> (no-op if it is not the active); waits up to
# 60s for a new active elsewhere.
ceph_mgr_fail_off()
{
    local evict=$1 active i
    active=$($CEPH mgr stat -f json 2>/dev/null | jq -r .active_name)
    [ "$active" = "$evict" ] || return 0
    $CEPH mgr fail
    for i in $(seq 30) ; do
        sleep 2
        active=$($CEPH mgr stat -f json 2>/dev/null | jq -r .active_name)
        [ -n "$active" -a "$active" != "$evict" ] && return 0
    done
    echo "ceph-mgr did not fail over off $evict" >&2
    return 1
}

# Fail the active mgr off <host>, then check the dashboard (it can wedge on
# failover) in the background; a failure is logged. No-op off the active.
ceph_mgr_handoff()
{
    local active=$($CEPH mgr stat -f json 2>/dev/null | jq -r .active_name)
    [ "$active" = "$1" ] || return 0
    ceph_mgr_fail_off "$1" || return 1
    setsid bash -c "$HEX_SDK ceph_mgr_dashboard_ensure >/dev/null 2>&1 || logger -t hex_sdk 'warning: ceph-mgr dashboard not serving after mgr handoff'" </dev/null >/dev/null 2>&1 &
}

ceph_mgr_dashboard_ensure()
{
    # Usage: ceph_mgr_dashboard_ensure [<evict-host>]
    # With <evict-host>: fail the active mgr off that host first (no-op if it
    # is not the active). Then make sure the dashboard answers on the active
    # mgr -- it wedges on failover (listener up, TLS never completes), so
    # bounce the module when the probe fails.
    local evict=$1
    local active=$($CEPH mgr stat -f json 2>/dev/null | jq -r .active_name)
    if [ -n "$evict" ] ; then
        [ "$active" = "$evict" ] || return 0
        ceph_mgr_fail_off "$evict" || return 1
        active=$($CEPH mgr stat -f json 2>/dev/null | jq -r .active_name)
    fi
    [ -n "$active" ] || return 1
    local port=7442
    grep -q "ha = false" $SETTINGS_TXT 2>/dev/null && port=7443
    local probe="timeout 5 curl -sIk https://$active:$port/ceph/"
    for i in $(seq 3) ; do
        $probe 2>/dev/null | grep -q "200 OK" && return 0
        sleep 5
    done
    $CEPH mgr module disable dashboard
    $CEPH mgr module enable dashboard
    for i in $(seq 12) ; do
        sleep 5
        $probe 2>/dev/null | grep -q "200 OK" && return 0
    done
    echo "ceph-mgr dashboard on $active not serving after module bounce" >&2
    return 1
}

# ---------------------------------------------------------------------------
# Device tiering (#840)
#
# "tier" means three unrelated things around this file, so everything below
# says device tier in full and nothing below is about the other two:
#
#   device tier   a named set of OSDs -- what these functions build
#   cache tier    Ceph's cache tiering (osd tier add, cachepool, target_max_bytes),
#                 the mechanism #840 exists to move away from
#   daemon tier   the mon / osd / mgr grouping in `ceph versions`, which is what
#                 the pre-existing ceph_tier_releases means by tier
#
# A device tier is a named set of OSDs carrying its own CRUSH device class,
# CRUSH rule, RBD pool and Cinder volume type -- all four share the tier's
# name. The order below is forced by Ceph: a rule cannot select a class that no
# OSD carries, so the class has to come first.
#
# Where the data starts moving depends on what the OSDs were doing before. For
# an OSD whose old class no rule selects through, nothing moves until step 4
# binds the pool. But if any rule is class-restricted to that old class -- the
# cache tiering path's rule-ssd / rule-hdd, or another device tier -- then
# step 1's
# rm-device-class changes that rule's OSD set immediately, and its pools start
# remapping right there. So the CLI layer's confirmation has to come before the
# first call into here, not before step 4; see the WP-5 contract in spec.md.
#
#   1  crush rm-device-class + set-device-class <name> <osd...>
#   2  crush rule create-replicated <name> default host <name>
#   3  ceph_create_pool <name> rbd <size>       -- never bare, see below
#   4  osd pool set <name> crush_rule <name>    -- the pool joins the tier here
#   5  os_volume_type_create <name> <name>
#   6  tuning registry -> hex_config -> Cinder backend      *** not done here ***
#
# Step 6 is what makes the volume type usable by Cinder. It belongs to the
# hex_config side and is deliberately absent: a device tier built by these
# functions is complete on the Ceph side and present in the Cinder catalog,
# and has no backend behind it yet.
#
# A bare `osd pool create` yields size 1 / min_size 1, and this cluster runs
# with `mon warn on pool no redundancy = false` so Ceph does not even warn --
# hence ceph_create_pool with an explicit size, then ceph_adjust_pool_size for
# the (size, min_size) pair, everywhere below.
#
# Ceph is imperative, so a failed create unwinds in reverse over what that
# invocation actually made: a half-built device tier is worse than a failed
# one. Note
# the asymmetry with ceph_device_tier_delete -- an unwind restores each OSD's
# previous device class, while a deliberate delete leaves the OSDs classless
# (settled on #840: the product does not guess what an OSD used to be).
#
# Input validation beyond argument sanity -- name collisions against existing
# rules / pools / volume types, "that OSD already belongs to another device
# tier" --
# lives in the CLI layer and is not duplicated here.
# ---------------------------------------------------------------------------

# The device tier registry, read the way config_cinder.cpp reads it: the
# cinder.storage.tier.%d.name array in settings.txt, one name per line in index
# order. An empty entry is how the policy file encodes an empty list, not a
# mistake, so it is dropped rather than reported.
#
# A non-zero return means the registry could not be read, which is a different
# answer from "there are no device tiers". The bulk crush_rule rewrites in
# ceph_osd_create_cache / ceph_osd_disable_cache have to tell those two apart
# (they read it through ceph_device_tier_names): reading "cannot tell" as
# "none" is what silently overwrites a device tier's placement.
_ceph_device_tier_registry()
{
    [ -r "$SETTINGS_TXT" ] || return 1
    awk '/^[[:space:]]*cinder\.storage\.tier\.[0-9]+\.name[[:space:]]*=/ {
             sub(/^[^=]*=[[:space:]]*/, "")
             sub(/[[:space:]]+$/, "")
             if ($0 != "") print
         }' "$SETTINGS_TXT"
}

# $1 - a pool name, $2 - names one per line: the registry as
# _ceph_device_tier_registry printed it, or, for the cache switch sweeps, every
# name ceph_device_tier_names printed.
#
# Exact whole-line match, never a shell pattern: the names in settings.txt have
# not been through _ceph_device_tier_name_ok -- the policy chain and
# `hex_config commit <settings>` both write this array without passing through
# the CLI -- so a registry entry can hold any byte at all, and one holding "*"
# used as a case pattern would skip every pool in the cluster.
_ceph_device_tier_is_registered()
{
    [ -n "$2" ] || return 1
    printf '%s\n' "$2" | grep -qxF -- "$1"
}

# A device tier's name becomes a pool name, and config_cinder.cpp's scan for
# legacy tiering matches "-pool" / "-ssd" as substrings rather than suffixes, so
# a device tier called "gold-ssd-1" would be picked up by that scan as well as
# by the registry. Everything else about the name is the CLI layer's business.
_ceph_device_tier_name_ok()
{
    local tier=$1
    if [ -z "$tier" ] ; then
        echo "Error: device tier name is empty" >&2
        return 1
    fi
    if echo "$tier" | grep -q -e '-pool' -e '-ssd' ; then
        echo "Error: device tier name $tier must not contain '-pool' or '-ssd'" >&2
        return 1
    fi
    # The built-in backend and the built-in volume type, by name. config_cinder.cpp
    # knows they are reserved (BUILTIN_STORAGE_BACKEND at :87, BUILTIN_VOLUME_TYPE
    # from constant.hpp) but only refuses the registry entry, while generating
    # backends -- which is after the class, the rule, the pool and the volume type
    # have all been created under that name. A tier called "ceph" got built, took a
    # volume type whose volume_backend_name resolves to the built-in backend, and
    # reported success while its volumes went to cinder-volumes.
    if [ "$tier" = "ceph" ] || [ "$tier" = "CubeStorage" ] ; then
        echo "Error: device tier name $tier is reserved by the built-in storage backend" >&2
        return 1
    fi
    return 0
}

# normalize "0" / "osd.0" to bare ids, one per line; fail on anything the
# cluster does not know rather than letting crush invent a bucket for it
_ceph_device_tier_osd_ids()
{
    local known=$($CEPH osd ls 2>/dev/null)
    if [ -z "$known" ] ; then
        echo "Error: cannot read the OSD list" >&2
        return 1
    fi
    local id=
    for a in "$@" ; do
        id=${a#osd.}
        if ! echo "$known" | grep -qx "$id" ; then
            echo "Error: no such OSD: $a" >&2
            return 1
        fi
        echo "$id"
    done
}

# Non-zero when the class could not be read, so that "no class" and "could not
# ask" stay apart. The create path saves this value to put back if it has to
# unwind: an empty answer that really means "the read failed" is how an OSD
# ends up with no class at all after a rollback that was supposed to restore it.
_ceph_device_tier_class_of_osd()
{
    local tree=
    tree=$($CEPH osd tree -f json 2>/dev/null) || return 1
    echo "$tree" | jq -r --argjson id "${1#osd.}" '.nodes[] | select(.id == $id) | .device_class // empty' 2>/dev/null || return 1
}

# how many distinct hosts carry an OSD of this device class
_ceph_device_tier_class_hosts()
{
    $CEPH osd tree -f json 2>/dev/null | jq -r --arg C "$1" '
        ([ .nodes[] | select(.type == "osd" and .device_class == $C) | .id ]) as $o
        | [ .nodes[] | select(.type == "host")
            | select( any(.children[]; . as $c | ($o | index($c)) != null) ) | .name ]
        | length'
}

# RF for a tier pool: the base pool's, because a tier carries user volumes just
# like the base pool does -- but never more replicas than there are hosts the
# tier's own rule can select. That rule is class-restricted, so a tier living on
# two of three hosts cannot reach the base pool's 3 and would sit undersized
# forever; `osd pool set size` fails quietly, so nothing would say so.
_ceph_device_tier_target_pool_size()
{
    local tier=$1
    local base=$($CEPH osd pool get $BUILTIN_BACKPOOL size -f json 2>/dev/null | jq -r '.size | numbers')
    local hosts=$(_ceph_device_tier_class_hosts $tier)
    if [ -z "$base" ] || [ -z "$hosts" ] || [ "$hosts" -lt 1 ] ; then
        echo "Error: cannot size device tier $tier (base pool size '${base:-?}', hosts '${hosts:-?}')" >&2
        return 1
    fi
    if [ "$base" -le "$hosts" ] ; then
        echo -n "$base"
    else
        echo -n "$hosts"
    fi
}

# anchored existence checks: whole names only, so "seki1" never matches an
# existing "seki1-ssd".
_ceph_device_tier_has_class() { $CEPH osd crush class ls 2>/dev/null | jq -r '.[]' | grep -qx "$1" ; }
_ceph_device_tier_has_rule()  { $CEPH osd crush rule ls 2>/dev/null | grep -qx "$1" ; }
_ceph_device_tier_has_pool()  { $CEPH osd pool ls 2>/dev/null | grep -qx "$1" ; }
_ceph_device_tier_has_vtype() { $OPENSTACK volume type list --long --format value -c Name 2>/dev/null | grep -qx "$1" ; }

# Tri-state CRUSH rule readback: 0 present, 1 read and absent, 2 unreadable.
#
# _ceph_device_tier_has_rule cannot answer this. A pipeline carries only the
# last command's status, so its non-zero is "the rule is not there" AND "the
# mon did not answer" -- fine for a caller that only skips work, wrong for the
# delete path, which uses the answer to license stripping the device class the
# rule selects through. Reading into a variable first keeps the command's own
# status, which is what tells absent from unknown.
_ceph_device_tier_rule_state()
{
    local rules=
    rules=$($CEPH osd crush rule ls 2>/dev/null) || return 2
    echo "$rules" | grep -qx "$1"
}

# pools bound to CRUSH rule $1, excluding pool $2. Returns non-zero when the
# question cannot be answered, so a caller can refuse to act on an answer it
# did not get. `.rule_id | numbers` keeps rule_id 0 -- a valid id -- from
# reading as absent, and `osd pool ls detail` reports crush_rule as an id while
# `osd pool get` reports a name, which is why the id is resolved first.
_ceph_device_tier_rule_users()
{
    local rule=$1
    local except=$2
    local pools_json=$($CEPH osd pool ls detail -f json 2>/dev/null)
    local rule_id=$($CEPH osd crush rule dump $rule -f json 2>/dev/null | jq -r '.rule_id | numbers')
    [ -n "$rule_id" ] || return 1
    echo "$pools_json" | jq -e 'length > 0' >/dev/null 2>&1 || return 1
    echo "$pools_json" | jq -r --argjson rid "$rule_id" --arg ex "$except" \
        '[ .[] | select(.crush_rule == $rid) | .pool_name | select(. != $ex) ] | join(" ")'
}

# wait for a class change to finish moving data. Same shape as
# ceph_osd_promote_disk: recovering_objects_per_sec goes null, confirm once,
# then stop. Bounded -- a caller that times out is told, not left believing the
# cluster settled.
_ceph_device_tier_wait_recovery()
{
    local tries=${1:-60}
    local recovering=
    for i in $(seq $tries) ; do
        sleep 10
        recovering=$($CEPH -s -f json | jq -r .pgmap.recovering_objects_per_sec)
        if [ "x$recovering" = "xnull" ] ; then
            sleep 5
            recovering=$($CEPH -s -f json | jq -r .pgmap.recovering_objects_per_sec)
            [ "x$recovering" = "xnull" ] && return 0
        else
            echo "recovering $recovering obj/sec"
        fi
    done
    # 2, not 1: the caller has to be able to tell "I stopped waiting" apart from
    # "the thing I was waiting on failed". Folding the two together made a
    # successful membership change report Error, and the operator's natural
    # response to that -- run it again -- is another whole-cluster rebalance.
    echo "Warning: still recovering after $((tries * 10))s; data movement continues in the background" >&2
    return 2
}

# Preflight shared by device tier create and update: both start data movement,
# and Ceph is much worse at two overlapping remappings than at one.
#
# What this refuses on is deliberately narrower than "not HEALTH_OK". Requiring
# HEALTH_OK sounds safe and is not usable: measured on the 1cc, a single
# BlueStore slow operation raises BLUESTORE_SLOW_OP_ALERT with
# bluestore_slow_ops_warn_threshold = 1 and bluestore_slow_ops_warn_lifetime =
# 86400, so one slow op blocks every device tier command for a day while all
# 945 PGs sit active+clean. A gate that has to be worked around by restarting
# OSDs is a gate operators learn to bypass.
#
# So the refusal is about the thing this operation can actually make worse: a
# replica or a PG that is missing NOW, a failure domain that is down, or a
# cluster with nowhere to put the data about to be moved. Everything else is
# reported and allowed through.
#
# Three things are deliberately NOT in that list:
#   - POOL_NO_REDUNDANCY, OSD_NEARFULL, POOL_NEARFULL: standing properties of
#     how a cluster is configured or filled, not a replica that went missing.
#     Blocking on those would rebuild the same trap -- a warning that never
#     clears on its own.
#   - the BlueStore / SLOW_OPS family and OSDMAP_FLAGS: latency and operator
#     flags, no bearing on redundancy.
#   - anything unrecognised: a check this list has not heard of is warned about,
#     not blocked. HEALTH_ERR is the backstop -- every error-level check refuses
#     regardless of its name, so an unknown severe condition still stops here.
#
# Reading the health is itself fail-closed: a status that cannot be read or
# parsed is unknown, never OK.
_ceph_device_tier_health_ok()
{
    # Checks meaning redundancy or availability is compromised right now, or
    # that the cluster cannot accept the data this is about to move.
    local unsafe="PG_AVAILABILITY PG_DEGRADED PG_DEGRADED_FULL PG_RECOVERY_FULL
                  PG_BACKFILL_FULL PG_DAMAGED OBJECT_UNFOUND
                  OSD_DOWN OSD_HOST_DOWN OSD_ROOT_DOWN OSD_FULL OSD_BACKFILLFULL
                  POOL_FULL MON_DOWN"

    local health=
    health=$($CEPH -s -f json 2>/dev/null) || {
        echo "Error: cannot read ceph status, so it cannot be established that changing" >&2
        echo "       device tier membership is safe; not proceeding" >&2
        return 1
    }

    local status=
    status=$(echo "$health" | jq -r '.health.status // empty' 2>/dev/null)
    if [ -z "$status" ] ; then
        echo "Error: ceph status could not be parsed, so it cannot be established that" >&2
        echo "       changing device tier membership is safe; not proceeding" >&2
        return 1
    fi

    # An absent checks object is an empty one; a checks object that cannot be
    # read is not.
    local names=
    names=$(echo "$health" | jq -r '.health.checks // {} | keys[]' 2>/dev/null) || {
        echo "Error: the ceph health checks could not be read; not changing device tier" >&2
        echo "       membership" >&2
        return 1
    }

    # Anchored, whole-name matching against the list above -- a check called
    # PG_DEGRADED_FULL must not be recognised as PG_DEGRADED, and neither must
    # a substring of anything else.
    local unsafe_list=
    unsafe_list=$(echo $unsafe | tr ' ' '\n')

    local blocking= advisory= n=
    for n in $names ; do
        if echo "$unsafe_list" | grep -qxF -- "$n" ; then
            blocking="$blocking $n"
        else
            advisory="$advisory $n"
        fi
    done

    if [ "$status" = "HEALTH_ERR" ] ; then
        local firing="$blocking$advisory"
        echo "Error: ceph is in HEALTH_ERR (${firing# }); not changing device tier" >&2
        echo "       membership" >&2
        return 1
    fi

    if [ -n "$blocking" ] ; then
        echo "Error: ceph reports${blocking} -- data redundancy or availability is already" >&2
        echo "       compromised, and changing device tier membership moves data. Not" >&2
        echo "       proceeding until that clears." >&2
        return 1
    fi

    if [ "x$(echo "$health" | jq -r .pgmap.recovering_objects_per_sec)" != "xnull" ] ; then
        echo "Error: cannot change device tier membership while ceph is recovering" >&2
        return 1
    fi

    if [ -n "$advisory" ] ; then
        echo "Warning: ceph is $status (${advisory# }), but none of those checks is" >&2
        echo "         about data redundancy or availability, so this is going ahead." >&2
    fi

    return 0
}

# Step 6 of the create order, and step 2 of the delete order: the registry entry
# the Cinder backend is generated from. config_cinder.cpp reads
# cinder.storage.tier.%d.name out of settings.txt; the policy chain in
# sdk_cinder.sh is what puts a name there.
#
# Reached through $HEX_SDK rather than called directly. hex_sdk sources only the
# module matching the command's own prefix (see /usr/sbin/hex_sdk:
# MOD=$(echo $1 | cut -d_ -f1)), so under a ceph_* command the sdk_cinder.sh
# functions are not defined at all -- a direct call would be a command-not-found
# 127, which is indistinguishable from an apply that failed. Same reason
# ceph_device_tier_delete reaches cinder_is_volume_type_in_use this way.
#
# The registry is per node and these edit this node's only; cube-cos-api runs
# ceph_device_tier_register / _unregister on the other controls (#2098).
_ceph_device_tier_registry_add()
{
    $HEX_SDK cinder_apply_storage_tier_creation "$1"
}

_ceph_device_tier_registry_del()
{
    $HEX_SDK cinder_apply_storage_tier_deletion "$1"
}

# this node's registry entry for a device tier, and its Cinder apply
ceph_device_tier_register()
{
    _ceph_device_tier_name_ok "$1" || return 1
    _ceph_device_tier_registry_add "$1"
}

ceph_device_tier_unregister()
{
    [ -n "$1" ] || return 1
    _ceph_device_tier_registry_del "$1"
}

# Delete takes the registry entry out first, on purpose: while a backend is
# still in enabled_backends its cinder-volume service keeps accepting volumes
# into a store that is about to go, and a volume left mid-delete cannot be
# cleaned up afterwards. The cost of that order is that every later failure
# leaves Ceph objects with no registered owner -- and ownership is decided from
# the registry, so the CLI then refuses to finish the job it started. Put the
# entry back, so the operator can fix the underlying problem and retry.
_ceph_device_tier_registry_restore()
{
    local tier=$1
    if _ceph_device_tier_registry_add "$tier" ; then
        echo "       Its registry entry has been put back; fix the above and run" >&2
        echo "       'tier delete $tier' again." >&2
        return 0
    fi
    echo "       WARNING: its registry entry could not be put back either, so this" >&2
    echo "       device tier is now unowned. Re-register it with" >&2
    echo "       'hex_sdk cinder_apply_storage_tier_creation $tier' before retrying." >&2
    return 1
}

# undo only what this create actually made. $2 is a word list out of
# "class rule pool vtype"; $3 is "<id>:<previous class>" pairs.
_ceph_device_tier_unwind_create()
{
    local tier=$1
    local made=$2
    local saved=$3
    local left=
    echo "Error: device tier $tier was not completed; unwinding what this run created" >&2
    if echo "$made" | grep -qw vtype ; then
        Quiet -n $OPENSTACK volume type delete $tier
        local vtypes=
        if vtypes=$($OPENSTACK volume type list --long --format value -c Name 2>/dev/null) ; then
            printf '%s\n' "$vtypes" | grep -qxF -- "$tier" && left="$left
  volume type $tier    openstack volume type delete $tier"
        else
            left="$left
  volume type $tier (could not be confirmed removed)"
        fi
    fi
    if echo "$made" | grep -qw pool ; then
        Quiet -n $CEPH osd pool delete $tier $tier --yes-i-really-really-mean-it
        local pools=
        if pools=$($CEPH osd pool ls 2>/dev/null) ; then
            printf '%s\n' "$pools" | grep -qxF -- "$tier" && left="$left
  pool $tier           ceph osd pool delete $tier $tier --yes-i-really-really-mean-it"
        else
            left="$left
  pool $tier (could not be confirmed removed)"
        fi
    fi
    if echo "$made" | grep -qw rule ; then
        Quiet -n $CEPH osd crush rule rm $tier
        local rules=
        if rules=$($CEPH osd crush rule ls 2>/dev/null) ; then
            printf '%s\n' "$rules" | grep -qxF -- "$tier" && left="$left
  CRUSH rule $tier     ceph osd crush rule rm $tier"
        else
            left="$left
  CRUSH rule $tier (could not be confirmed removed)"
        fi
    fi
    if echo "$made" | grep -qw class ; then
        local id= cls=
        for pair in $saved ; do
            id=${pair%%:*}
            cls=${pair#*:}
            Quiet -n $CEPH osd crush rm-device-class osd.$id
            # Empty here means the OSD genuinely had no class: create refuses to
            # touch an OSD whose class it could not read, so no entry is ever
            # recorded for one.
            if [ -n "$cls" ] ; then
                Quiet -n $CEPH osd crush set-device-class $cls osd.$id
            fi
        done
    fi

    # A rollback that could not roll back has to say so. Everything above runs
    # through `Quiet -n`, which returns 0 whatever happened, so the only honest
    # signal is a readback -- and a leftover rule and pool with no registry
    # entry behind them are reported by nothing else: ceph_device_tier_names
    # only calls a name unmanaged when all three of class, rule and pool are
    # present, and the class has just been stripped. The operator would next
    # meet this as "the name is already taken by a CRUSH rule" on their retry.
    if [ -n "$left" ] ; then
        echo "Error: the unwind did not remove everything. Still present:" >&2
        echo "$left" >&2
        echo "       Remove them before creating device tier $tier again." >&2
        return 1
    fi
    return 0
}

# params:
# $1    - tier name
# $2... - OSD ids ("0" or "osd.0")
ceph_device_tier_create()
{
    local tier=$1
    shift
    if [ -z "$tier" ] || [ $# -lt 1 ] ; then
        # $0 inside hex_sdk is /usr/sbin/hex_sdk, which names the wrong thing
        echo "Usage: hex_sdk ${FUNCNAME[0]} <tier-name> <osd id> [<osd id>...]"
        ceph_device_tier_list
        return 1
    fi
    _ceph_device_tier_name_ok "$tier" || return 1

    local ids=
    ids=$(_ceph_device_tier_osd_ids "$@") || return 1
    local osd_list=
    for i in $ids ; do osd_list="$osd_list osd.$i" ; done

    # re-running the same command must not build a second copy of anything
    if _ceph_device_tier_has_class $tier && _ceph_device_tier_has_rule $tier && \
       _ceph_device_tier_has_pool $tier && _ceph_device_tier_has_vtype $tier ; then
        echo "device tier $tier already exists (osd: $($CEPH osd crush class ls-osd $tier 2>/dev/null | tr '\n' ' '))"
        echo "use 'hex_sdk ceph_device_tier_update $tier <osd id>...' to change its members"
        # Registering is part of existing, so the idempotent branch has to do it
        # too: a run that built every Ceph and Cinder object and then failed at
        # step 6 leaves a tier whose volume type has no backend, and re-running
        # create is how that gets completed. Returning 0 here without this would
        # make the repair unreachable and the failure permanent.
        if ! _ceph_device_tier_registry_add "$tier" ; then
            echo "Error: device tier $tier exists but is not registered as a Cinder" >&2
            echo "       backend; its volume type has no backend until this is re-run" >&2
            return 1
        fi
        return 0
    fi

    _ceph_device_tier_health_ok || return 1

    local made=
    local saved=
    local cls=

    # 1) device class. rm first: an OSD carries exactly one class, and
    #    set-device-class on an OSD that already has one fails with EBUSY.
    #    Create only ever adds; taking an OSD out of a tier is ceph_device_tier_update.
    for i in $ids ; do
        if ! cls=$(_ceph_device_tier_class_of_osd $i) ; then
            echo "Error: cannot read the current device class of osd.$i;" >&2
            echo "       not changing it, because it could not be put back" >&2
            _ceph_device_tier_unwind_create "$tier" "$made" "$saved"
            return 1
        fi
        [ "$cls" = "$tier" ] && continue
        saved="$saved $i:$cls"
        made="$made class"
        if ! $CEPH osd crush rm-device-class osd.$i >/dev/null 2>&1 ; then
            echo "Error: cannot clear the device class of osd.$i" >&2
            _ceph_device_tier_unwind_create "$tier" "$made" "$saved"
            return 1
        fi
        if ! $CEPH osd crush set-device-class $tier osd.$i >/dev/null 2>&1 ; then
            echo "Error: cannot set device class $tier on osd.$i" >&2
            _ceph_device_tier_unwind_create "$tier" "$made" "$saved"
            return 1
        fi
    done

    # 2) rule. Only possible once some OSD carries the class.
    if ! _ceph_device_tier_has_rule $tier ; then
        if ! $CEPH osd crush rule create-replicated $tier default host $tier >/dev/null 2>&1 ; then
            echo "Error: cannot create CRUSH rule $tier" >&2
            _ceph_device_tier_unwind_create "$tier" "$made" "$saved"
            return 1
        fi
        made="$made rule"
    fi

    # 3) pool, with an explicit RF
    local size=
    size=$(_ceph_device_tier_target_pool_size $tier) || {
        _ceph_device_tier_unwind_create "$tier" "$made" "$saved"
        return 1
    }
    if ! _ceph_device_tier_has_pool $tier ; then
        Quiet -n ceph_create_pool $tier rbd $size
        if ! _ceph_device_tier_has_pool $tier ; then
            echo "Error: pool $tier was not created" >&2
            _ceph_device_tier_unwind_create "$tier" "$made" "$saved"
            return 1
        fi
        made="$made pool"
    fi
    Quiet -n ceph_adjust_pool_size $tier $size

    # 4) bind the pool to the rule -- data starts moving here
    if [ "$($CEPH osd pool get $tier crush_rule -f json 2>/dev/null | jq -r .crush_rule)" != "$tier" ] ; then
        if ! $CEPH osd pool set $tier crush_rule $tier >/dev/null 2>&1 ; then
            echo "Error: cannot bind pool $tier to CRUSH rule $tier" >&2
            _ceph_device_tier_unwind_create "$tier" "$made" "$saved"
            return 1
        fi
    fi

    # 5) Cinder volume type. The catalog is read with its exit status kept: an
    #    existence helper would fold "OpenStack is broken" into "the volume type
    #    is not there", and here that reads as a failed create -- which would
    #    unwind and delete the pool this run just built.
    #
    #    So an unreadable answer does NOT unwind. Everything on the Ceph side is
    #    already correct at this point, ceph_device_tier_list flags the tier as
    #    no-volume-type, and re-running create completes it. Keeping repairable
    #    state beats destroying good work over a blip. Only a catalog that is
    #    readable AND does not list the type is a real failure.
    local vtypes=
    if ! vtypes=$($OPENSTACK volume type list --long --format value -c Name 2>/dev/null) ; then
        echo "Error: cannot read the volume type list; device tier $tier is complete on" >&2
        echo "       the Ceph side but has no volume type yet -- re-run this command" >&2
        return 1
    fi
    if ! echo "$vtypes" | grep -qx "$tier" ; then
        Quiet -n $HEX_SDK os_volume_type_create $tier $tier
        if ! vtypes=$($OPENSTACK volume type list --long --format value -c Name 2>/dev/null) ; then
            echo "Error: cannot confirm volume type $tier was created; re-run this command" >&2
            return 1
        fi
        if ! echo "$vtypes" | grep -qx "$tier" ; then
            echo "Error: volume type $tier was not created" >&2
            _ceph_device_tier_unwind_create "$tier" "$made" "$saved"
            return 1
        fi
        made="$made vtype"
    fi

    # 6) the registry entry, which is what generates the Cinder backend.
    #
    #    Everything before this point is already consistent between Ceph and
    #    Cinder, so a failure here is reported and left repairable rather than
    #    unwound: destroying a correct tier because a config apply failed is
    #    worse than a tier whose volume type has no backend yet, which
    #    ceph_device_tier_list flags and re-running create fixes.
    if ! _ceph_device_tier_registry_add "$tier" ; then
        echo "Error: device tier $tier was created on$osd_list but could not be" >&2
        echo "       registered as a Cinder backend; the volume type exists with no" >&2
        echo "       backend behind it -- re-run this command to finish" >&2
        return 1
    fi

    echo "device tier $tier created on$osd_list (pool size $size)"
    return 0
}

# params:
# $1    - tier name
# $2... - the OSD ids the tier should consist of afterwards
ceph_device_tier_update()
{
    local tier=$1
    shift
    if [ -z "$tier" ] || [ $# -lt 1 ] ; then
        echo "Usage: hex_sdk ${FUNCNAME[0]} <tier-name> <osd id> [<osd id>...]"
        ceph_device_tier_list
        return 1
    fi
    if ! _ceph_device_tier_has_class $tier || ! _ceph_device_tier_has_rule $tier ; then
        echo "Error: no such device tier: $tier" >&2
        ceph_device_tier_list
        return 1
    fi

    local want= have=
    want=$(_ceph_device_tier_osd_ids "$@") || return 1
    # Not `local have=$(...)`: local's own status masks the command's. An
    # unreadable membership list would read as an empty tier -- every requested
    # OSD an addition (so members already in it get taken out and re-added,
    # which moves data), every existing member missing from the removal list,
    # and the success line at the end a statement about a set nobody read.
    if ! have=$($CEPH osd crush class ls-osd $tier 2>/dev/null) ; then
        echo "Error: cannot read the members of device tier $tier; not changing it" >&2
        return 1
    fi

    local add= remove=
    for i in $want ; do
        echo "$have" | grep -qx "$i" || add="$add $i"
    done
    for i in $have ; do
        echo "$want" | grep -qx "$i" || remove="$remove $i"
    done

    if [ -z "$add" ] && [ -z "$remove" ] ; then
        echo "device tier $tier already consists of $(echo $want)"
        return 0
    fi
    # the rule would select nothing, and every pool bound to it would go dark
    if [ -z "$want" ] ; then
        echo "Error: a device tier cannot be left with no OSD; use ceph_device_tier_delete instead" >&2
        return 1
    fi

    _ceph_device_tier_health_ok || return 1

    # The class change is the whole of the movement. It used to be preceded by
    # `ceph osd out` on every OSD about to change class, on the theory that
    # emptying them first made the movement one remapping rather than two.
    # Measured on a three-node cluster it is the other way round (#1464):
    #
    #   `osd out` reweights an OSD to zero for EVERY pool, so every pool that
    #   lands on it drains -- and on `osd in` refills. A pool bound to the
    #   classless `replicated_rule`, which is what the pools of a default
    #   deployment use, is not affected by a device class change at all, so
    #   both of those movements are work done for nothing: 42182 of 305043
    #   objects misplaced (13.8%) while the tier's own pool held 2806 objects,
    #   with backfill on glance-images, cinder-volumes, cephfs_data,
    #   default.rgw.* and ephemeral-vms -- and exactly one PG on the tier.
    #
    #   The create path is the control for that measurement: it makes the same
    #   class change without `osd out`, and the cluster stays HEALTH_OK with
    #   every PG active+clean.
    #
    # A pool bound to a class-scoped rule (`take default~<class>`) is the case
    # `osd out` was written for, and it is worse off with it, not better. Both
    # ways end at the same CRUSH state; what differs is how many states they
    # pass through, and every step between them moves data. Computed with
    # crushtool against this cluster's own map, 128 PGs on such a rule:
    #
    #   leaving the OSDs in:  71 PGs remap, in one step
    #   marking them out:     51 (out) + 50 (class change) + 0 (in) = 101
    #
    # The last step is free only because the OSD has left the class by then --
    # which is the whole reason marking it out bought nothing. The OSD has to
    # drain off a class-scoped pool when it leaves that class either way.
    #
    # Nothing below is allowed to fail quietly. There is no data-level rollback
    # -- objects that have moved cannot be moved back, and pretending otherwise
    # would be the worse lie -- so the contract is: check every step, stop at
    # the first failure, say what state that leaves behind, and return non-zero.

    local rc=0
    local failed=
    local moved=
    local cls=
    for i in $add ; do
        cls=$(_ceph_device_tier_class_of_osd $i) || cls="(unknown)"
        if ! $CEPH osd crush rm-device-class osd.$i >/dev/null 2>&1 || \
           ! $CEPH osd crush set-device-class $tier osd.$i >/dev/null 2>&1 ; then
            failed="$failed osd.$i"
            break
        fi
        echo "osd.$i: ${cls:-(no class)} -> $tier"
        moved="$moved osd.$i"
    done
    if [ -z "$failed" ] ; then
        for i in $remove ; do
            if ! $CEPH osd crush rm-device-class osd.$i >/dev/null 2>&1 ; then
                failed="$failed osd.$i"
                break
            fi
            echo "osd.$i: $tier -> (no class)"
            moved="$moved osd.$i"
        done
    fi
    if [ -n "$failed" ] ; then
        echo "Error: device class change failed on$failed; stopped there" >&2
        [ -n "$moved" ] && echo "       already changed:$moved" >&2
        rc=1
    fi

    # data can be moving whether or not a step failed, so this is not skipped
    _ceph_device_tier_wait_recovery
    case $? in
        0) ;;
        2) # Timed out waiting, which is not a failure of the update: the class
           #  change above either succeeded or was already reported. Recovery
           #  finishing is Ceph's business and continues without us.
           echo "Note: recovery for device tier $tier is still running in the background;" >&2
           echo "      the membership change itself is complete. Check with 'ceph -s'." >&2
           ;;
        *) rc=1 ;;
    esac
    # membership changed, so the achievable RF may have too. ceph_adjust_pool_size
    # swallows its own failures, so the result is read back rather than trusted.
    #
    # Both halves are read back, because that function sets a pair --
    # (size, min_size = max(1, size - 1)) -- and they fail independently. A pool
    # that took the new size and kept the old min_size passes a size-only check
    # while being the half that actually decides whether the pool still accepts
    # writes with a host down: a tier resized 3 -> 2 whose min_size stayed 2 is a
    # pool that stops on the first failure, reported as a successful update.
    local size=
    if size=$(_ceph_device_tier_target_pool_size $tier) ; then
        Quiet -n ceph_adjust_pool_size $tier $size
        local want_min=$(( size - 1 ))
        [ $want_min -lt 1 ] && want_min=1
        local got=$($CEPH osd pool get $tier size -f json 2>/dev/null | jq -r '.size | numbers')
        local got_min=$($CEPH osd pool get $tier min_size -f json 2>/dev/null | jq -r '.min_size | numbers')
        if [ "$got" != "$size" ] ; then
            echo "Error: pool $tier size is ${got:-unreadable}, expected $size" >&2
            rc=1
        fi
        if [ "$got_min" != "$want_min" ] ; then
            echo "Error: pool $tier min_size is ${got_min:-unreadable}, expected $want_min" >&2
            rc=1
        fi
    else
        echo "Error: device tier $tier membership changed but its pool could not be resized" >&2
        rc=1
    fi

    if [ $rc -ne 0 ] ; then
        echo "Error: device tier $tier update did not complete; it now consists of" >&2
        echo "       [$($CEPH osd crush class ls-osd $tier 2>/dev/null | tr '\n' ' ')]" >&2
        return $rc
    fi

    # The line below is a statement about what the tier now holds, so it is read
    # back rather than inferred from the steps having returned 0 -- the same
    # reason the delete path reads the class list back after stripping it. A
    # set-device-class that returns 0 without taking effect is otherwise
    # reported as a completed membership change.
    local now=
    if ! now=$($CEPH osd crush class ls-osd $tier 2>/dev/null) ; then
        echo "Error: device tier $tier was changed but its membership could not be" >&2
        echo "       read back; it may not consist of $(echo $want)" >&2
        return 1
    fi
    if [ "$(echo $now | tr ' ' '\n' | sort -n | tr '\n' ' ')" != \
         "$(echo $want | tr ' ' '\n' | sort -n | tr '\n' ' ')" ] ; then
        echo "Error: device tier $tier consists of [$(echo $now)], not the requested" >&2
        echo "       [$(echo $want)]" >&2
        return 1
    fi
    echo "device tier $tier now consists of $(echo $want) (pool size $size)"
    return 0
}

# params:
# $1 - tier name
ceph_device_tier_delete()
{
    local tier=$1
    if [ -z "$tier" ] ; then
        echo "Usage: hex_sdk ${FUNCNAME[0]} <tier-name>"
        ceph_device_tier_list
        return 1
    fi

    # 0) Read everything this function will decide on, once, up front, and stop
    #    if any of it cannot be read.
    #
    #    Re-querying was the bug. An existence helper folds "the service is
    #    broken" and "it is not there" into the same non-zero, so a Keystone
    #    blip between the readability probe and the in-use gate read as "there
    #    is no volume type", the guard was skipped, and the pool went anyway.
    #    Command substitution carries the command's own exit status, which is
    #    what tells the two apart -- so the answer is one query kept, not more
    #    probes.
    local vtypes= pools= rules= members=
    if ! vtypes=$($OPENSTACK volume type list --long --format value -c Name 2>/dev/null) ; then
        echo "Error: cannot read the volume type list, so 'not in use' cannot be" >&2
        echo "       established; not deleting device tier $tier" >&2
        return 1
    fi
    if ! pools=$($CEPH osd pool ls 2>/dev/null) ; then
        echo "Error: cannot read the pool list; not deleting device tier $tier" >&2
        return 1
    fi
    if ! rules=$($CEPH osd crush rule ls 2>/dev/null) ; then
        echo "Error: cannot read the CRUSH rule list; not deleting device tier $tier" >&2
        return 1
    fi
    if ! members=$($CEPH osd crush class ls-osd $tier 2>/dev/null) ; then
        echo "Error: cannot read the members of device tier $tier; not deleting it" >&2
        return 1
    fi

    local has_vtype=1 has_pool=1 has_rule=1
    echo "$vtypes" | grep -qx "$tier" && has_vtype=0
    echo "$pools"  | grep -qx "$tier" && has_pool=0
    echo "$rules"  | grep -qx "$tier" && has_rule=0

    # 1) refuse while volumes still use it.
    #
    #    cinder_is_volume_type_in_use exits 0 for "in use" AND for "could not
    #    tell", which is the right answer on a destructive path -- so it is not
    #    wrapped in Quiet and its return value is not discarded.
    #
    #    It has to be reached by shelling back out through hex_sdk. hex_sdk
    #    sources only the module matching the command's own prefix (see
    #    /usr/sbin/hex_sdk: MOD=$(echo $1 | cut -d_ -f1)), so under
    #    ceph_device_tier_delete the sdk_cinder.sh functions are simply not defined --
    #    calling one directly would be a command-not-found returning 127, which
    #    reads as "not in use". Same reason ceph_create_group_ssdpool reaches
    #    os_volume_type_create through $HEX_SDK.
    #
    #    That shell-out also returns 1 when hex_sdk could not run the function
    #    at all, which is indistinguishable from "no volumes", so a negative
    #    answer is only trusted once the volume list is known to be readable.
    if [ $has_vtype -eq 0 ] ; then
        if $HEX_SDK cinder_is_volume_type_in_use "$tier" ; then
            echo "Error: volume type $tier is still in use by at least one volume," >&2
            echo "       or the volume list could not be read; not deleting device tier $tier" >&2
            return 1
        fi
        if ! $OPENSTACK volume list --all-projects -f json 2>/dev/null \
             | jq -e 'type == "array"' >/dev/null 2>&1 ; then
            echo "Error: cannot read the volume list, so 'not in use' cannot be trusted;" >&2
            echo "       not deleting device tier $tier" >&2
            return 1
        fi
    fi

    # 2) the registry entry, and with it the generated Cinder backend, come out
    #    before the volume type and the pool do. Cinder pointing at a pool that
    #    has already been deleted is the one ordering here that cannot be
    #    repaired by re-running: the backend keeps accepting volumes into a
    #    store that is gone, and the volume type cannot be deleted once they
    #    exist. Nothing has been destroyed yet at this point, so a failure just
    #    stops.
    if ! _ceph_device_tier_registry_del "$tier" ; then
        echo "Error: cannot take device tier $tier out of the storage registry;" >&2
        echo "       nothing else has been deleted" >&2
        return 1
    fi

    # 3) volume type. The poll has to re-read, because it is waiting for a
    #    change -- but a read that fails is "unknown", never "gone".
    if [ $has_vtype -eq 0 ] ; then
        Quiet -n $OPENSTACK volume type delete $tier
        local gone=1 probe=
        for i in {1..15} ; do
            if probe=$($OPENSTACK volume type list --long --format value -c Name 2>/dev/null) ; then
                echo "$probe" | grep -qx "$tier" || { gone=0 ; break ; }
            fi
            sleep 1
        done
        if [ $gone -ne 0 ] ; then
            echo "Error: volume type $tier was not confirmed deleted -- still listed, or" >&2
            echo "       the list stopped being readable; the pool and CRUSH rule are" >&2
            echo "       left alone." >&2
            _ceph_device_tier_registry_restore "$tier"
            return 1
        fi
    fi

    # 4) pool
    if [ $has_pool -eq 0 ] ; then
        Quiet -n $CEPH osd pool delete $tier $tier --yes-i-really-really-mean-it
        if ! pools=$($CEPH osd pool ls 2>/dev/null) ; then
            echo "Error: cannot confirm pool $tier was deleted; leaving its rule and" >&2
            echo "       OSD classes alone." >&2
            _ceph_device_tier_registry_restore "$tier"
            return 1
        fi
        if echo "$pools" | grep -qx "$tier" ; then
            echo "Error: pool $tier was not deleted; leaving its rule and OSD classes alone." >&2
            _ceph_device_tier_registry_restore "$tier"
            return 1
        fi
    fi

    # 5) CRUSH rule, once no pool is left using it. CRUSH refuses to remove a
    #    rule that is still in use, and an orphan rule is not harmless: a later
    #    create-replicated on the same name is a silent no-op that returns 0
    #    even when the arguments differ.
    local rule_kept=1 rule_why= rule_subject="the CRUSH rule and "
    if [ $has_rule -eq 0 ] ; then
        local users=
        if ! users=$(_ceph_device_tier_rule_users $tier $tier) ; then
            echo "Warning: cannot tell whether CRUSH rule $tier is still in use;" >&2
            echo "         keeping the rule and the device class that makes it work" >&2
            rule_kept=0
            rule_why="it cannot be confirmed that nothing else selects through it"
        elif [ -n "$users" ] ; then
            echo "Keeping CRUSH rule $tier and its device class: still used by $users"
            rule_kept=0
            rule_why="something else still selects through that rule"
        else
            # Not Quiet -n, and then read back anyway. This is the step whose
            # success licenses stripping the device class below, and it can go
            # wrong three ways: the rm returns non-zero, the rm returns 0
            # without the rule going away, or the readback itself is
            # unavailable so neither can be established. Only a read that
            # succeeded and did not find the rule licenses the next step --
            # anything else followed by the class removal leaves a rule
            # selecting nothing, which is the outage the next step's comment
            # exists to avoid.
            local rm_rc=0 rule_state=0
            Quiet $CEPH osd crush rule rm $tier
            rm_rc=$?
            _ceph_device_tier_rule_state $tier
            rule_state=$?
            if [ $rule_state -eq 0 ] ; then
                echo "Error: CRUSH rule $tier is still present after removing it;" >&2
                echo "       keeping the device class so the rule keeps selecting" >&2
                rule_kept=0
                rule_why="removing the rule did not take effect"
            elif [ $rule_state -ne 1 ] ; then
                echo "Error: the CRUSH rule list stopped being readable, so it cannot be" >&2
                echo "       established that rule $tier went; keeping the device class" >&2
                echo "       that makes it work" >&2
                rule_kept=0
                rule_why="it cannot be confirmed that the rule went"
            elif [ $rm_rc -ne 0 ] ; then
                # The rule is provably gone, so saying it was kept would be a
                # lie -- but an rm that failed and yet took effect is not
                # understood, and the classes are the half that can still be
                # put back by hand.
                echo "Error: removing CRUSH rule $tier reported a failure even though the" >&2
                echo "       rule is gone; keeping the device class until that is understood" >&2
                rule_kept=0
                rule_subject=
                rule_why="removing the rule reported a failure"
            fi
        fi
    fi

    # 6) the OSDs go back to having no device class -- but only if the rule
    #    actually went. Stripping the class while keeping the rule would leave
    #    that rule selecting nothing and every pool still bound to it would go
    #    dark: refusing to remove a rule because someone uses it and then
    #    destroying what makes it work is worse than doing either alone.
    #
    #    They are deliberately not restored to hdd/ssd -- what an OSD used to be
    #    is not recorded anywhere, and guessing was ruled out on #840.
    if [ $rule_kept -eq 0 ] ; then
        echo "device tier $tier partially deleted: the volume type and the pool are gone,"
        echo "${rule_subject}osd$(for i in $members ; do echo -n ".$i" ; done) keep the"
        echo "device class $tier because $rule_why."
        return 1
    fi

    # Each removal is checked, and then the membership is read back, for the
    # same reason as the rule above: an OSD that silently kept the class is
    # still selected by anything reaching for it, and the line below is a
    # statement about every member. Reporting a clean delete over a partial one
    # is how an OSD ends up carrying a class nobody is looking for.
    local failed=
    for i in $members ; do
        Quiet $CEPH osd crush rm-device-class osd.$i || failed="$failed osd.$i"
    done

    # An unreadable class list is "unknown", never "gone" -- command
    # substitution carries the command's own status, which is what tells the two
    # apart here as it does on the delete path above. The parse is the second
    # half of that read and gets the same treatment: `ceph` exiting 0 with
    # output jq cannot parse is an answer nobody got, and letting it fall
    # through the grep would report a clean delete on the strength of it.
    local stuck= classes= names=
    if classes=$($CEPH osd crush class ls 2>/dev/null) && \
       names=$(echo "$classes" | jq -r '.[]' 2>/dev/null) ; then
        if echo "$names" | grep -qx "$tier" ; then
            stuck=$($CEPH osd crush class ls-osd $tier 2>/dev/null | sed 's/^/osd./' | tr '\n' ' ')
            [ -n "$stuck" ] || stuck="(the class is still there but its members could not be listed)"
        fi
    else
        stuck="(the device class list could not be read)"
    fi

    if [ -n "$failed" ] || [ -n "$stuck" ] ; then
        echo "Error: device tier $tier only partially deleted -- the volume type, the" >&2
        echo "       pool and the CRUSH rule are gone, but the device class is not" >&2
        [ -n "$failed" ] && echo "       rm-device-class failed on:$failed" >&2
        [ -n "$stuck" ]  && echo "       still carrying device class $tier: $stuck" >&2
        return 1
    fi

    echo "device tier $tier deleted; osd$(for i in $members ; do echo -n ".$i" ; done) left with no device class"
    return 0
}

# Lists what the Ceph side has against what the registry says, because the two
# disagree in both directions and each direction has its own consequence: a
# tier Ceph has but the registry does not is a volume type with no backend
# behind it, and a registry entry with nothing on the Ceph side is a Cinder
# backend pointing at a pool that does not exist.
#
# A tier is recognised on the Ceph side by its own shape -- a device class with
# a CRUSH rule and a pool of the same name -- which is a derivation. The
# registry is the authority for what was meant to be there.
ceph_device_tier_list()
{
    $CEPH -s >/dev/null 2>&1 || return 1

    # An unreadable registry is unknown, never "no tiers registered". Printing
    # not-registered against every tier because settings.txt could not be read
    # would send the operator to re-run create on tiers that are registered --
    # the same mistake in reverse as the sweeps in ceph_osd_create_cache, which
    # is why _ceph_device_tier_registry reports the difference at all.
    local registry= registry_ok=0
    registry=$(_ceph_device_tier_registry) || registry_ok=1

    # The four lists this table is built from, read once and checked once. The
    # rule the queries further down this file follow applies here too: a list
    # that could not be read is unknown, never empty. Reading them inside
    # `for tier in $(... | jq ...)` threw the status away, and an enumeration
    # that comes back empty because the mons were mid-election prints every
    # registered tier as "registered-but-absent" -- which reads as "your tiers
    # are gone" and sends the operator to rebuild what is already there.
    local classes= class_names= rules= pools= vtypes=
    classes=$($CEPH osd crush class ls 2>/dev/null) || {
        echo "Error: cannot read the device class list; not listing device tiers" >&2
        return 1
    }
    class_names=$(echo "$classes" | jq -r '.[]' 2>/dev/null) || {
        echo "Error: cannot parse the device class list; not listing device tiers" >&2
        return 1
    }
    rules=$($CEPH osd crush rule ls 2>/dev/null) || {
        echo "Error: cannot read the CRUSH rule list; not listing device tiers" >&2
        return 1
    }
    pools=$($CEPH osd pool ls 2>/dev/null) || {
        echo "Error: cannot read the pool list; not listing device tiers" >&2
        return 1
    }
    # A volume type list that cannot be read would put "no" in the VTYPE column
    # of every row, which is the same false negative one column over.
    vtypes=$($OPENSTACK volume type list --long --format value -c Name 2>/dev/null) || {
        echo "Error: cannot read the volume type list; not listing device tiers" >&2
        return 1
    }

    printf "%-16s %-8s %-6s %-11s %-10s %-6s %-6s %s\n" \
        DEVICE_TIER OSD HOSTS POOL_SZ/MIN POOL_RULE VTYPE REGIST NOTE
    local tier= osds= hosts= size= min_size= prule= vtype= reg= note= seen=
    for tier in $class_names ; do
        printf '%s\n' "$rules" | grep -qxF -- "$tier" || continue
        printf '%s\n' "$pools" | grep -qxF -- "$tier" || continue
        osds=$($CEPH osd crush class ls-osd $tier 2>/dev/null | tr '\n' ',' | sed 's/,$//')
        hosts=$(_ceph_device_tier_class_hosts $tier)
        size=$($CEPH osd pool get $tier size -f json 2>/dev/null | jq -r '.size | numbers')
        min_size=$($CEPH osd pool get $tier min_size -f json 2>/dev/null | jq -r '.min_size | numbers')
        prule=$($CEPH osd pool get $tier crush_rule -f json 2>/dev/null | jq -r .crush_rule)
        printf '%s\n' "$vtypes" | grep -qxF -- "$tier" && vtype=yes || vtype=no
        note=
        [ "$prule" = "$tier" ] || note="$note pool-not-on-its-rule"
        [ "$vtype" = "yes" ] || note="$note no-volume-type"
        [ -n "$size" ] && [ -n "$hosts" ] && [ "$size" -gt "$hosts" ] && note="$note rf-above-host-count"
        [ "${size:-0}" = "1" ] && note="$note no-redundancy"
        if [ $registry_ok -ne 0 ] ; then
            reg="?"
            note="$note registry-unreadable"
        elif _ceph_device_tier_is_registered "$tier" "$registry" ; then
            reg=yes
        else
            reg=no
            note="$note not-registered"
        fi
        seen="$seen$tier
"
        printf "%-16s %-8s %-6s %-11s %-10s %-6s %-6s %s\n" \
            "$tier" "${osds:--}" "${hosts:-?}" "${size:-?}/${min_size:-?}" "$prule" "$vtype" "$reg" "${note:- ok}"
    done

    # Registry entries with no device tier behind them. Whole-line matching
    # against what was printed above, never a shell pattern: these names have
    # not been through the CLI's guard, so one of them can be any byte at all.
    [ $registry_ok -eq 0 ] || return 0
    local entry=
    while IFS= read -r entry ; do
        [ -n "$entry" ] || continue
        printf '%s' "$seen" | grep -qxF -- "$entry" && continue
        printf '%s\n' "$vtypes" | grep -qxF -- "$entry" && vtype=yes || vtype=no
        printf "%-16s %-8s %-6s %-11s %-10s %-6s %-6s %s\n" \
            "$entry" "-" "-" "-/-" "-" "$vtype" yes "registered-but-absent"
    done <<< "$registry"
}

# ---------------------------------------------------------------------------
# Data queries for cli_ceph.cpp.
#
# The device tier CLI is the only place input can be validated -- an indexed
# tuning array cannot be checked by hex_config, whose cinder CONFIG_MODULE has
# no validate slot -- so the rules live there and these only answer questions.
#
# What they all have in common: each returns non-zero rather than an empty
# answer when it cannot answer, so the CLI can refuse to decide on a reading it
# did not get. A name checked against a list that failed to load is not
# checked. Command substitution keeps the command's own exit status, which is
# what makes that possible here; a pipeline would throw it away.
# ---------------------------------------------------------------------------

# Every name a new device tier must not reuse, as "<kind>|<name>": its name
# becomes all four of a device class, a CRUSH rule, a pool and a Cinder volume
# type, so a collision with any one of them is a collision.
ceph_device_tier_names_taken()
{
    local classes= names= rules= pools= vtypes=
    classes=$($CEPH osd crush class ls 2>/dev/null) || return 1
    names=$(echo "$classes" | jq -r '.[]' 2>/dev/null) || return 1
    rules=$($CEPH osd crush rule ls 2>/dev/null) || return 1
    pools=$($CEPH osd pool ls 2>/dev/null) || return 1
    vtypes=$($OPENSTACK volume type list --long --format value -c Name 2>/dev/null) || return 1
    echo "$names"  | awk 'length {print "class|" $0}'
    echo "$rules"  | awk 'length {print "rule|" $0}'
    echo "$pools"  | awk 'length {print "pool|" $0}'
    echo "$vtypes" | awk 'length {print "vtype|" $0}'
    return 0
}

# The device tiers, as "<state>|<name>", one per line. The state is what says
# whether this CLI owns the thing, and how much of it Ceph still has:
#
#   registered       in the registry, and Ceph has the class + rule + pool
#   registry-partial in the registry, and Ceph has SOME of the three
#   registry-only    in the registry, and Ceph is known to have NONE of them --
#                    a Cinder backend advertising a pool that does not exist
#   unmanaged        Ceph has all three, the registry does not list it
#
# The distinction is the ownership boundary the design draws, not a detail. A
# device class with a same-named rule and pool is what a device tier looks
# like, but looking like one is not being one: customers hand-build exactly
# that shape (#1335 lists computehdd / computessd / smarthealth on one site),
# and the registry -- not the shape -- is what says a tier came from here. A
# caller that cannot tell the two apart will offer someone else's storage for
# deletion.
#
# The cache switch sweeps are the one caller that drops the state on purpose:
# what they must not do is rewrite a crush_rule, and that moves the data of a
# lookalike as surely as a tier's, so every name here is off limits to them.
#
# registry-partial is separate from registry-only because the caller does
# different things with them: registry-only licenses taking the registry entry
# out on the stated grounds that there is nothing on the Ceph side, and that
# statement has to be true. A tier holding a class and a rule but no pool is
# not "nothing on the Ceph side"; unregistering it would leave those objects
# with no owner and no record.
#
# Every read here is fail-closed, and none of them may be a bare pipeline.
# _ceph_device_tier_has_rule and friends cannot be used: a pipeline carries
# only its last command's status, so their non-zero means "not there" AND "the
# mon did not answer" -- see _ceph_device_tier_rule_state's comment, which
# calls that tolerable for a caller that only skips work and wrong for the
# delete path. This caller is the delete path's evidence, so it takes the
# strict reading: three lists, read once each, each with its own status kept.
# Answering "registry-only" because a query blipped is how a live tier gets
# unregistered and its pool orphaned.
#
# An unreadable registry is a hard failure rather than "nothing is registered":
# ownership cannot be decided without it, and every name would come back
# unmanaged, which reads as "this CLI owns none of these".
ceph_device_tier_names()
{
    $CEPH -s >/dev/null 2>&1 || return 1

    local registry=
    registry=$(_ceph_device_tier_registry) || return 1

    local classes= class_names= rules= pools=
    classes=$($CEPH osd crush class ls 2>/dev/null) || return 1
    class_names=$(echo "$classes" | jq -r '.[]' 2>/dev/null) || return 1
    rules=$($CEPH osd crush rule ls 2>/dev/null) || return 1
    pools=$($CEPH osd pool ls 2>/dev/null) || return 1

    # Every name either side knows about: the classes Ceph has, plus whatever
    # the registry lists. A registry entry has not been through the CLI's name
    # guard and can hold any byte, so every comparison below is -F and -x --
    # whole-line, literal, never a shell pattern and never a substring.
    local candidates=
    candidates=$(printf '%s\n%s\n' "$class_names" "$registry" | awk 'length && !seen[$0]++')

    local name= has_class= has_rule= has_pool=
    while IFS= read -r name ; do
        [ -n "$name" ] || continue

        has_class=1 ; has_rule=1 ; has_pool=1
        printf '%s\n' "$class_names" | grep -qxF -- "$name" && has_class=0
        printf '%s\n' "$rules"       | grep -qxF -- "$name" && has_rule=0
        printf '%s\n' "$pools"       | grep -qxF -- "$name" && has_pool=0

        if _ceph_device_tier_is_registered "$name" "$registry" ; then
            if [ $has_class -eq 0 ] && [ $has_rule -eq 0 ] && [ $has_pool -eq 0 ] ; then
                echo "registered|$name"
            elif [ $has_class -ne 0 ] && [ $has_rule -ne 0 ] && [ $has_pool -ne 0 ] ; then
                echo "registry-only|$name"
            else
                echo "registry-partial|$name"
            fi
        elif [ $has_class -eq 0 ] && [ $has_rule -eq 0 ] && [ $has_pool -eq 0 ] ; then
            # A lookalike. Reported so the CLI can refuse it by name rather
            # than fall through to a collision message that does not say why.
            echo "unmanaged|$name"
        fi

        # An unregistered name with only some of the three is not listed at
        # all: a device class with no rule and no pool of its own name is just
        # a device class, which every cluster has, and none of this CLI's
        # business.
    done <<< "$candidates"

    return 0
}

# "<id>|<host>|<device class>|<status>" for every OSD the cluster knows.
#
# The CLI needs all four: to refuse an OSD that does not exist rather than let
# CRUSH invent a bucket for it, to show which hosts a tier would be carved
# across, to say out loud that an OSD is being taken out of the class it
# already carries, and to work out a tier's current members without a second
# round trip.
ceph_device_tier_osd_table()
{
    local tree=
    tree=$($CEPH osd tree -f json 2>/dev/null) || return 1
    echo "$tree" | jq -e '.nodes | type == "array"' >/dev/null 2>&1 || return 1
    echo "$tree" | jq -r '
        [ .nodes[] | select(.type == "host") ] as $hosts
        | .nodes[] | select(.type == "osd") | . as $osd
        | ( [ $hosts[] | select( any(.children[]?; . == $osd.id) ) | .name ] | first // "?" ) as $host
        | "\($osd.id)|\($host)|\($osd.device_class // "")|\($osd.status // "?")"'
}

# The pools whose CRUSH rule selects OSDs through device class $1.
#
# This is the impact of taking an OSD out of that class, and it is what the
# CLI's confirmation has to show. A class-restricted rule loses a candidate the
# moment the class changes, so these pools start moving data then -- not at the
# later step that binds the new tier's pool to its own rule. When no rule
# selects by this class the answer is genuinely empty, which is why an
# unreadable one has to be a non-zero return instead.
ceph_device_tier_class_users()
{
    local cls=$1
    [ -n "$cls" ] || return 1
    local rules= pools= ids=
    rules=$($CEPH osd crush rule dump -f json 2>/dev/null) || return 1
    pools=$($CEPH osd pool ls detail -f json 2>/dev/null) || return 1
    echo "$rules" | jq -e 'type == "array"' >/dev/null 2>&1 || return 1
    echo "$pools" | jq -e 'type == "array"' >/dev/null 2>&1 || return 1
    # "default~ssd" is how a class-restricted step names its root. Split on the
    # tilde and compare the whole tail: a suffix match would let class "sd"
    # answer for "default~ssd".
    ids=$(echo "$rules" | jq -c --arg c "$cls" \
        '[ .[] | select( any(.steps[]?;
             ((.item_name // "") | split("~")) as $p
             | ($p | length) > 1 and ($p | last) == $c) ) | .rule_id ]') || return 1
    echo "$pools" | jq -r --argjson ids "$ids" \
        '[ .[] | select( .crush_rule as $r | $ids | index($r) != null ) | .pool_name ] | join(" ")'
}
