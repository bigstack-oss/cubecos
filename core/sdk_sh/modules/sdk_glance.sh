# CUBE SDK

# PROG must be set before sourcing this file
if [ -z "$PROG" ] ; then
    echo "Error: PROG not set" >&2
    exit 1
fi

glance_lift_quota_for_volume_image()
{
    local service_project_id="$($OPENSTACK project show --domain default service -c id -f value)"
    $OPENSTACK quota set --gigabytes -1 "$service_project_id"
    $OPENSTACK quota set --volumes -1 "$service_project_id"
}

# The virtio-win drivers as a public ISO image, for a Windows install to mount as a
# second CD (#2294). It is made from /usr/share/virtio-win, which ships without smbus
# (nova.mk, #560), and written under /var/tmp: virt-v2v reads any ISO it finds in
# /usr/share/virtio-win. Debug symbols (*.pdb, 1.2 GiB of the 1.6) are left out. The
# volume label is plain virtio-win, as Windows shows only 16 characters of it. One
# image per virtio-win release, tagged virtio-win; once it is in place, any other public
# image of this project with the tag, from an older release or an upload that did not
# finish, is deleted where glance allows it.
glance_virtio_win_import()
{
    local src=${VIRTIO_WIN:-/usr/share/virtio-win}
    local ver
    ver=$(rpm -q --qf '%{VERSION}' virtio-win 2>/dev/null) || return 0
    [ -d "$src/drivers/by-driver" ] || return 0
    local name=virtio-win-$ver
    local project images id iname status owner found='' stale=''
    project=$($OPENSTACK token issue -f value -c project_id) || return 1
    images=$($OPENSTACK image list --public --tag virtio-win --long \
        -f value -c ID -c Name -c Status -c Project) || return 1
    while read -r id iname status owner ; do
        [ -n "$id" ] && [ "$owner" = "$project" ] || continue
        if [ -z "$found" ] && [ "$iname" = "$name" ] && [ "$status" = "active" ] ; then
            found=$id
        else
            stale="$stale $id"
        fi
    done <<< "$images"

    if [ -z "$found" ] ; then
        local dir rc=0
        dir=$(mktemp -d /var/tmp/virtio-win.XXXXXX) || return 1
        xorrisofs -quiet -J -joliet-long -R -V virtio-win -m '*.pdb' -o "$dir/$name.iso" -graft-points \
            "$src/drivers/by-driver" "$src/drivers/by-os" "/guest-agent=$src/guest-agent" \
            "$src/installer" &&
            $OPENSTACK image create --public --disk-format iso --container-format bare \
                --tag virtio-win --file "$dir/$name.iso" "$name" >/dev/null || rc=1
        rm -rf "$dir"
        [ "$rc" = 0 ] || return 1
    fi
    for id in $stale ; do
        $OPENSTACK image delete "$id" >/dev/null 2>&1
    done
    return 0
}
