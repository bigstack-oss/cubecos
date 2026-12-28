# CUBE SDK

# PROG must be set before sourcing this file
if [ -z "$PROG" ] ; then
    echo "Error: PROG not set" >&2
    exit 1
fi

# One libvirt read per running domain, as an XML block and a stats block with markers
# between them. Two virsh calls per domain rather than one domstats for the whole host,
# because domstats keys its output by domain name and every label below needs the XML
# anyway -- so the second call saves nothing and costs a name-to-uuid mapping.
_instance_metrics_dump()
{
    local name

    for name in $(timeout 20 virsh list --name --state-running 2>/dev/null) ; do
        [ -n "$name" ] || continue
        timeout 10 virsh dumpxml "$name" 2>/dev/null
        echo "@@STATS@@"
        timeout 10 virsh domstats --cpu-total --vcpu --balloon --block --interface "$name" 2>/dev/null
        echo "@@END@@"
    done
}

# Per-instance L3 cache occupancy via Intel RDT CMT (resctrl): one mon group per running
# qemu (mon_groups/<uuid>), synced every run. Prints "<uuid> <bytes>"; nothing without CMT.
# Paths are overridable for the unit test.
_INSTANCE_L3_ROOT=/sys/fs/resctrl
_INSTANCE_L3_CPUINFO=/proc/cpuinfo
_INSTANCE_L3_PROC=/proc
_INSTANCE_L3_RUN=/run/libvirt/qemu

_instance_l3_mount()
{
    grep -qw resctrl /proc/filesystems 2>/dev/null || return 1
    mount -t resctrl resctrl $_INSTANCE_L3_ROOT 2>/dev/null
}

_instance_l3_collect()
{
    local root=$_INSTANCE_L3_ROOT proc=$_INSTANCE_L3_PROC
    local re='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    local pidf pid uuid g tid f v sum live=" " d

    grep -qw cqm_occup_llc $_INSTANCE_L3_CPUINFO 2>/dev/null || return 0
    if [ ! -d $root/info/L3_MON ] ; then
        _instance_l3_mount || return 0
        [ -d $root/info/L3_MON ] || return 0
    fi
    grep -qx llc_occupancy $root/info/L3_MON/mon_features 2>/dev/null || return 0
    [ -d $root/mon_groups ] || return 0

    for pidf in $_INSTANCE_L3_RUN/*.pid ; do
        [ -f "$pidf" ] || continue
        read -r pid < "$pidf" 2>/dev/null
        [ -n "$pid" ] && [ -r $proc/$pid/cmdline ] || continue
        uuid=$(tr '\0' '\n' < $proc/$pid/cmdline | grep -A1 -x -- -uuid | tail -n1)
        [[ "$uuid" =~ $re ]] || continue
        # Threads already in a non-default control group (libvirt cachetune) are left alone;
        # moving them into a root mon group would drop their cache allocation.
        if [ -r $proc/$pid/cpu_resctrl_groups ] && \
           ! grep -qx 'res:/\?' $proc/$pid/cpu_resctrl_groups ; then
            continue
        fi
        live="$live$uuid "
        g=$root/mon_groups/$uuid
        [ -d $g ] || mkdir $g 2>/dev/null || continue
        # new threads inherit the group; re-adding covers a restarted domain
        for tid in $(ls $proc/$pid/task 2>/dev/null) ; do
            echo $tid > $g/tasks 2>/dev/null
        done
        sum=""
        for f in $g/mon_data/mon_L3_*/llc_occupancy ; do
            [ -r "$f" ] || continue
            read -r v < "$f" 2>/dev/null
            [[ "$v" =~ ^[0-9]+$ ]] || continue
            sum=$(( ${sum:-0} + v ))
        done
        [ -n "$sum" ] && echo "$uuid $sum"
    done

    # Prune groups of instances no longer running here; only uuid-named groups are ours.
    for d in $root/mon_groups/* ; do
        [ -d "$d" ] || continue
        uuid=${d##*/}
        [[ "$uuid" =~ $re ]] || continue
        [[ "$live" == *" $uuid "* ]] || rmdir "$d" 2>/dev/null
    done
    return 0
}

# Per-instance metrics, written as a node_exporter textfile.
#
# Nothing else in the stack produces them. node_exporter covers the host half and no
# packaged exporter covers the VM half: the upstream libvirt exporter has had no commit
# since June 2021 and prometheus-community declined to adopt it, which fails the same
# provenance test that rejected kafka_exporter. Ceilometer plus sg-core would cover it, at
# the cost of two more services, another bus consumer and a second agent on every compute
# node -- for twelve series that can be read out of libvirt directly.
#
# Three consumers, and they are why the shape is what it is:
#
#   Watcher       ceilometer_cpu and ceilometer_memory_usage, through its prometheus
#                 datasource, for the workload_balance strategy; ceilometer_cpu_l3_cache
#                 (bytes, from _instance_l3_collect) for noisy_neighbor.
#   Grafana       the Instance and Top Instances dashboards, both of which were monasca's.
#   Alertmanager  the VM CPU and memory alerts, Prometheus rules in cube-alerts.yml.
#
# Until #767 the same read also produced an influx half under monasca's measurement names
# (vm.cpu.utilization_norm_perc, vm.mem.free_perc, vm.io.*, vm.net.*), posted to Kapacitor's
# write proxy on :9092 for the per-project VM alert templates and CubeCMP. It went with
# Kapacitor, which was its only way into InfluxDB.
#
# The names are Watcher's, not ours, and the two it reads are not negotiable. Its prometheus
# datasource hardcodes instance_cpu_usage -> ceilometer_cpu and instance_ram_usage ->
# ceilometer_memory_usage in METRIC_MAP, and _build_prometheus_query then dispatches on the
# meter name and raises "Cannot process prometheus meter" for anything it does not
# recognise. metric_map_path can rename the meter but that only breaks the dispatch, so
# emitting the ceilometer names kept the backported datasource pristine, which let #670 drop
# the patch entirely on Epoxy, which ships it. The rest of the family follows the
# same convention, the ceilometer meter name with dots turned to underscores, so that if
# CubeCOS ever does adopt ceilometer every consumer here keeps working unchanged.
#
# Units follow from Watcher's own arithmetic, so its two are fixed:
#   ceilometer_cpu            counter, cumulative NANOSECONDS. Watcher computes
#                             clamp_max((rate(...)/10e+8) * (100/vcpus), 100), so seconds
#                             would read 1e9 times low and always clamp to nothing.
#   ceilometer_memory_usage   gauge, MEBIBYTES, read with avg_over_time. workload_balance
#                             divides by node.memory, which nova reports in MiB.
#
# ceilometer_cpu is the whole qemu process, I/O threads included (librbd on a ceph disk),
# so under disk I/O it reads several times what the guest sees (#897). The human-facing
# CPU figures -- dashboards, vm.cpu.utilization_norm_perc -- use cube_instance_vcpu_time,
# the vCPU threads only. Watcher keeps the whole-process figure: that is the host load.
#
# There are three memory figures here and they are not interchangeable. libvirt reports
# `available` (what the guest can see), `unused` (the guest's MemFree) and `usable` (the
# guest's MemAvailable -- MemFree plus the page cache it could reclaim). balloon.rss, the
# qemu process's resident set, is a fourth and is none of them: it carries emulator
# overhead and on a 128 MiB Cirros guest measured 120 MiB against a guest-used 28 MiB.
#
#   ceilometer_memory_usage            available - unused, which is exactly what
#                                      ceilometer's inspect_memory_usage computes for its
#                                      memory.usage meter. Watcher's meter, Watcher's
#                                      definition.
#   cube_instance_memory_visible_mb    available.
#   cube_instance_memory_usable_mb     usable.
#
# The last two are outside the ceilometer family because ceilometer has no meter for
# either: its `memory` is the flavor's RAM, not what the guest ended up seeing. They exist
# because the human-facing consumers -- the Grafana gauge and the VM memory alert -- are
# defined against monasca's vm.mem.free_perc, and that is `usable / available * 100`.
# Measured on the accept-3cc Cirros guest: available 112676 KiB, unused 83116, usable
# 93064, so monasca reported 17.4% used where the ceilometer definition gives 26.2%.
# Publishing one number and calling it both would either move every VM memory alert
# operators have tuned, or misstate an upstream meter. So both are published, and which
# one a consumer reads is a deliberate choice rather than an accident of naming.
#
# Everything else is a counter straight out of libvirt, left cumulative. monasca published
# pre-divided rates (vm.io.read_bytes_sec and friends) because InfluxDB had no rate operator
# worth using; Prometheus has rate(), and a counter survives a missed scrape where a
# collector-computed rate does not.
#
# No nova API call is needed for any of the labels. nova sets the libvirt domain UUID to the
# instance UUID -- so `resource` is already the value Watcher looks for in the label named by
# instance_uuid_label -- and it writes the name, the owning project and the flavor into the
# domain XML as a nova:instance metadata block, which is where the rest come from. That
# matters on a compute node, which holds no OpenStack credentials and should not need any to
# report on the domains it is running.
#
# Usage: $PROG instance_metrics_collect [textfile_dir]
instance_metrics_collect()
{
    local dir=${1:-/var/lib/node_exporter/textfile}
    local out=$dir/cube_instance_metrics.prom
    local l3

    # Runs wherever node_exporter does, which is every role. A node with no hypervisor has
    # no virsh and produces nothing rather than an error -- the series simply do not exist
    # for it, which is what a scrape should see.
    command -v virsh >/dev/null 2>&1 || return 0
    mkdir -p "$dir" || return 1

    l3=$(MakeTemp)
    _instance_l3_collect > "$l3"
    _instance_metrics_dump | awk -v OUT="$out.tmp" -v L3="$l3" '
function esc(v) {
    gsub(/\\/, "\\\\", v)
    gsub(/"/, "\\\"", v)
    return v
}
# The XML is entity-encoded and a label value must not be. & is expanded last, or an
# encoded &amp;lt; would come back out as a tag delimiter. \047 is the apostrophe, spelled
# in octal so this whole program can stay a single-quoted shell word.
function unent(v) {
    gsub(/&lt;/, "<", v)
    gsub(/&gt;/, ">", v)
    gsub(/&quot;/, "\"", v)
    gsub(/&apos;/, "\047", v)
    gsub(/&amp;/, "\\&", v)
    return v
}
# Text of <tag ...>text</tag>, attributes or not -- nova:project carries the project id as
# one, so a form that only understands <tag> would miss it.
function tagval(line, tag,   s, rest, g, e) {
    s = index(line, "<" tag)
    if (s == 0) return ""
    rest = substr(line, s + length(tag) + 1)
    g = index(rest, ">")
    if (g == 0) return ""
    rest = substr(rest, g + 1)
    e = index(rest, "</" tag ">")
    if (e == 0) return ""
    return unent(substr(rest, 1, e - 1))
}
# Either quote: nova writes its metadata with double quotes, libvirt the rest with single.
function attrval(line, attr,   s, q, rest, e) {
    s = index(line, " " attr "=")
    if (s == 0) return ""
    rest = substr(line, s + length(attr) + 2)
    q = substr(rest, 1, 1)
    rest = substr(rest, 2)
    e = index(rest, q)
    if (e == 0) return ""
    return unent(substr(rest, 1, e - 1))
}
# The Cinder volume a disk is: nova writes the volume id as its <serial>, and the backend
# names the rbd image or file volume-<id>. Empty for an ephemeral or config-drive disk.
function volid(serial, src) {
    if (length(serial) == 36 && serial ~ /^[0-9a-f-]+$/) return serial
    if (match(src, /volume-[0-9a-f-]+/) && RLENGTH == 43) return substr(src, RSTART + 7, 36)
    return ""
}
function emit(metric, extra, value) {
    if (value == "") return
    printf "%s{resource=\"%s\",project=\"%s\",project_name=\"%s\",name=\"%s\"%s} %s\n",
           metric, esc(uuid), esc(project), esc(project_name), esc(name), extra, value > OUT
}
function reset() {
    uuid = ""; domname = ""; name = ""; project = ""; project_name = ""; vcpus = ""
    in_meta = 0 ; in_disk = 0
    delete st
    delete vol
}
function flush(   i, cnt, dev, extra, avail, unused, usable, vt) {
    if (uuid == "") return
    # A domain libvirt is running but nova did not create. Nothing in CubeCOS makes one,
    # but the label still has to be defined rather than left holding the previous domain.
    if (name == "") name = domname

    emit("ceilometer_cpu", "", st["cpu.time"])
    emit("ceilometer_vcpus", "", vcpus)
    if (uuid in l3v) emit("ceilometer_cpu_l3_cache", "", l3v[uuid])

    # sum of the online vCPU times; omitted when libvirt reports none
    vt = ""
    cnt = st["vcpu.current"] + 0
    for (i = 0; i < cnt; i++)
        if (("vcpu." i ".time") in st) vt += st["vcpu." i ".time"]
    if (vt != "") vt = sprintf("%.0f", vt)
    emit("cube_instance_vcpu_time", "", vt)

    # All three come from the guest balloon driver, so a guest without virtio-balloon
    # reports none of them and every memory series is omitted for it -- the same thing
    # monasca does, where the check logs "Balloon driver not active/available on guest" and
    # publishes nothing. Omitting is deliberate: substituting balloon.rss would keep the
    # series alive while quietly changing what it measures, which is worse for a threshold
    # than an absent series. Each is guarded on its own because an older virtio-balloon
    # reports available and unused without usable.
    #
    # KiB -> MiB, and not rounded to whole MiB: on a 128 MiB guest a truncation moved the
    # percentage the Grafana gauge shows by nearly a point, which is the sort of drift that
    # makes a dashboard and an alert disagree for no reason.
    avail = st["balloon.available"]
    unused = st["balloon.unused"]
    usable = st["balloon.usable"]
    if (avail != "") {
        emit("cube_instance_memory_visible_mb", "", avail / 1024)
        if (unused != "")
            emit("ceilometer_memory_usage", "", (avail - unused) / 1024)
        if (usable != "")
            emit("cube_instance_memory_usable_mb", "", usable / 1024)
    }

    cnt = st["block.count"] + 0
    for (i = 0; i < cnt; i++) {
        dev = st["block." i ".name"]
        if (dev == "") continue
        extra = sprintf(",device=\"%s\"", esc(dev))
        if (vol[dev] != "") extra = extra sprintf(",volume=\"%s\"", esc(vol[dev]))
        emit("ceilometer_disk_device_read_bytes", extra, st["block." i ".rd.bytes"])
        emit("ceilometer_disk_device_write_bytes", extra, st["block." i ".wr.bytes"])
        emit("ceilometer_disk_device_read_requests", extra, st["block." i ".rd.reqs"])
        emit("ceilometer_disk_device_write_requests", extra, st["block." i ".wr.reqs"])
        emit("ceilometer_disk_device_read_latency", extra, st["block." i ".rd.times"])
        emit("ceilometer_disk_device_write_latency", extra, st["block." i ".wr.times"])
        emit("cube_instance_disk_flush_requests", extra, st["block." i ".fl.reqs"])
        emit("cube_instance_disk_flush_time", extra, st["block." i ".fl.times"])
    }

    cnt = st["net.count"] + 0
    for (i = 0; i < cnt; i++) {
        dev = st["net." i ".name"]
        if (dev == "") continue
        extra = sprintf(",device=\"%s\"", esc(dev))
        emit("ceilometer_network_incoming_bytes", extra, st["net." i ".rx.bytes"])
        emit("ceilometer_network_outgoing_bytes", extra, st["net." i ".tx.bytes"])
        emit("ceilometer_network_incoming_packets", extra, st["net." i ".rx.pkts"])
        emit("ceilometer_network_outgoing_packets", extra, st["net." i ".tx.pkts"])
    }

}
BEGIN {
    while ((getline line < L3) > 0) {
        split(line, a, " ")
        l3v[a[1]] = a[2]
    }
    close(L3)

    reset()
    print "# HELP ceilometer_cpu Cumulative CPU time consumed by the instance in nanoseconds." > OUT
    print "# TYPE ceilometer_cpu counter" > OUT
    print "# HELP cube_instance_vcpu_time Cumulative CPU time of the instance vCPUs in nanoseconds, emulator and I/O threads excluded." > OUT
    print "# TYPE cube_instance_vcpu_time counter" > OUT
    print "# HELP ceilometer_vcpus Virtual CPUs allocated to the instance." > OUT
    print "# TYPE ceilometer_vcpus gauge" > OUT
    print "# HELP ceilometer_cpu_l3_cache L3 cache occupied by the instance in bytes (Intel RDT CMT)." > OUT
    print "# TYPE ceilometer_cpu_l3_cache gauge" > OUT
    print "# HELP ceilometer_memory_usage Guest memory in use in megabytes, libvirt available minus unused." > OUT
    print "# TYPE ceilometer_memory_usage gauge" > OUT
    print "# HELP cube_instance_memory_visible_mb Memory the guest OS can see in megabytes, libvirt balloon.available." > OUT
    print "# TYPE cube_instance_memory_visible_mb gauge" > OUT
    print "# HELP cube_instance_memory_usable_mb Memory the guest OS could still allocate in megabytes, libvirt balloon.usable." > OUT
    print "# TYPE cube_instance_memory_usable_mb gauge" > OUT
    print "# HELP ceilometer_disk_device_read_bytes Cumulative bytes read from a virtual disk." > OUT
    print "# TYPE ceilometer_disk_device_read_bytes counter" > OUT
    print "# HELP ceilometer_disk_device_write_bytes Cumulative bytes written to a virtual disk." > OUT
    print "# TYPE ceilometer_disk_device_write_bytes counter" > OUT
    print "# HELP ceilometer_disk_device_read_requests Cumulative read requests to a virtual disk." > OUT
    print "# TYPE ceilometer_disk_device_read_requests counter" > OUT
    print "# HELP ceilometer_disk_device_write_requests Cumulative write requests to a virtual disk." > OUT
    print "# TYPE ceilometer_disk_device_write_requests counter" > OUT
    print "# HELP ceilometer_disk_device_read_latency Cumulative time spent on reads from a virtual disk in nanoseconds." > OUT
    print "# TYPE ceilometer_disk_device_read_latency counter" > OUT
    print "# HELP ceilometer_disk_device_write_latency Cumulative time spent on writes to a virtual disk in nanoseconds." > OUT
    print "# TYPE ceilometer_disk_device_write_latency counter" > OUT
    print "# HELP cube_instance_disk_flush_requests Cumulative flush requests to a virtual disk." > OUT
    print "# TYPE cube_instance_disk_flush_requests counter" > OUT
    print "# HELP cube_instance_disk_flush_time Cumulative time spent on flushes of a virtual disk in nanoseconds." > OUT
    print "# TYPE cube_instance_disk_flush_time counter" > OUT
    print "# HELP ceilometer_network_incoming_bytes Cumulative bytes received on a virtual interface." > OUT
    print "# TYPE ceilometer_network_incoming_bytes counter" > OUT
    print "# HELP ceilometer_network_outgoing_bytes Cumulative bytes sent on a virtual interface." > OUT
    print "# TYPE ceilometer_network_outgoing_bytes counter" > OUT
    print "# HELP ceilometer_network_incoming_packets Cumulative packets received on a virtual interface." > OUT
    print "# TYPE ceilometer_network_incoming_packets counter" > OUT
    print "# HELP ceilometer_network_outgoing_packets Cumulative packets sent on a virtual interface." > OUT
    print "# TYPE ceilometer_network_outgoing_packets counter" > OUT
}
$0 == "@@STATS@@" { section = "stats" ; next }
$0 == "@@END@@"   { flush() ; reset() ; section = "" ; next }
section == "stats" {
    n = index($0, "=")
    if (n > 1) {
        k = $0 ; sub(/^[ \t]+/, "", k) ; k = substr(k, 1, index(k, "=") - 1)
        st[k] = substr($0, n + 1)
    }
    next
}
# The bare <uuid> is the domain own id; every other uuid in the XML is an attribute
# (nova:project, nova:user, nova:root, nova:port) and cannot match this.
/^[ \t]*<uuid>/             { if (uuid == "") uuid = tagval($0, "uuid") ; next }
/^[ \t]*<name>/             { if (domname == "") domname = tagval($0, "name") ; next }
/<nova:instance /           { in_meta = 1 }
/<\/nova:instance>/         { in_meta = 0 }
in_meta && /<nova:name>/    { name = tagval($0, "nova:name") }
in_meta && /<nova:vcpus>/   { vcpus = tagval($0, "nova:vcpus") }
in_meta && /<nova:project / { project = attrval($0, "uuid") ; project_name = tagval($0, "nova:project") }
/<disk /                    { in_disk = 1 ; dserial = "" ; dsrc = "" ; dtarget = "" }
in_disk && /<serial>/       { dserial = tagval($0, "serial") }
in_disk && /<source / && dsrc == "" { dsrc = attrval($0, "name") attrval($0, "file") attrval($0, "dev") }
in_disk && /<target /       { dtarget = attrval($0, "dev") }
in_disk && /<\/disk>/       { if (dtarget != "") vol[dtarget] = volid(dserial, dsrc) ; in_disk = 0 }
' || { rm -f "$out.tmp" ; RemoveTempFiles ; return 1 ; }

    # node_exporter reads the whole directory on every scrape, so a half-written file is a
    # parse error that fails the entire textfile collector, not just these series. Rename
    # rather than write in place.
    mv -f "$out.tmp" "$out"

    RemoveTempFiles
}
