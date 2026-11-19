#!/bin/bash
#
# Unit test for the per-disk series of instance_metrics_collect (../modules/sdk_instance.sh).
#
# A disk that is a Cinder volume carries the volume id in a `volume` label, so a volume's I/O
# can be read without knowing which instance or device it is attached to. Nova writes the id
# as the disk's <serial>; the rbd or file source volume-<id> names it too, and stands in when
# the serial is missing. Ephemeral and config-drive disks get no volume label.
#
# The latency counters are libvirt's rd.times and wr.times under ceilometer's own meter names,
# disk.device.read.latency and disk.device.write.latency, cumulative nanoseconds. Flushes have
# no ceilometer meter, so they are cube_instance_*.
#
# Self-contained: sources the module (functions only) with the state path redirected, and
# stubs libvirt, date and the shipper.
#   Run: bash test_instance_metrics_disk_volume.sh   (exit 0 = pass)
#
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="$DIR/../modules/sdk_instance.sh"
T=$(mktemp -d)

sed "s#/run/cube_instance_metrics.state#$T/state#" "$SRC" > $T/sdk_instance.sh
PROG=test source $T/sdk_instance.sh
type instance_metrics_collect >/dev/null 2>&1 || { echo "FAIL: instance_metrics_collect not loaded"; exit 1; }

pass=0 fail=0
chk() { if [ "$2" = "$3" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $1: got [$2] want [$3]"; fi; }

virsh() { :; }
date() { echo 1000 ; }
MakeTemp() { mktemp -p "$T" ; }
RemoveTempFiles() { :; }
_instance_metrics_ship() { cp "$1" "$T/lp" ; }
_instance_l3_collect() { :; }

U1=11111111-1111-1111-1111-111111111111
VS=aaaaaaaa-0000-4000-8000-000000000001   # rbd volume with a serial
VF=bbbbbbbb-0000-4000-8000-000000000002   # file-backed volume, no serial
U2=22222222-2222-2222-2222-222222222222   # a second instance, to show labels do not leak
blk() {   # index name rd.times wr.times fl.reqs fl.times
    printf '  block.%s.name=%s\n  block.%s.rd.reqs=10\n  block.%s.rd.bytes=4096\n  block.%s.rd.times=%s\n  block.%s.wr.reqs=20\n  block.%s.wr.bytes=8192\n  block.%s.wr.times=%s\n  block.%s.fl.reqs=%s\n  block.%s.fl.times=%s\n' \
           $1 $2 $1 $1 $1 $3 $1 $1 $1 $4 $1 $5 $1 $6
}
_instance_metrics_dump() {
    cat <<EOF
<domain type='kvm'>
  <name>instance-00000001</name>
  <uuid>$U1</uuid>
  <metadata>
    <nova:instance xmlns:nova="http://openstack.org/xmlns/libvirt/nova/1.1">
      <nova:name>vm1</nova:name>
      <nova:owner>
        <nova:project uuid="p1">admin</nova:project>
      </nova:owner>
    </nova:instance>
  </metadata>
  <devices>
    <disk type='network' device='disk'>
      <source protocol='rbd' name='ephemeral-vms/${U1}_disk' index='4'>
        <host name='10.0.0.1' port='6789'/>
      </source>
      <target dev='sda' bus='scsi'/>
    </disk>
    <disk type='network' device='disk'>
      <source protocol='rbd' name='cinder-volumes/volume-$VS' index='3'>
      </source>
      <target dev='sdb' bus='scsi'/>
      <serial>$VS</serial>
    </disk>
    <disk type='file' device='disk'>
      <source file='/var/lib/nova/mnt/0123abcd/volume-$VF' index='2'/>
      <backingStore/>
      <target dev='vdc' bus='virtio'/>
    </disk>
    <disk type='network' device='cdrom'>
      <source protocol='rbd' name='ephemeral-vms/${U1}_disk.config' index='1'>
      </source>
      <target dev='sdd' bus='sata'/>
      <readonly/>
    </disk>
  </devices>
  <sysinfo type='smbios'>
    <system>
      <entry name='serial'>$U1</entry>
    </system>
  </sysinfo>
</domain>
@@STATS@@
Domain: 'instance-00000001'
  cpu.time=1000
  block.count=4
$(blk 0 sda 100 200 3 300)
$(blk 1 sdb 5000000000 7000000000 40 900000000)
$(blk 2 vdc 1 2 0 0)
$(blk 3 sdd 9 0 0 0)
@@END@@
<domain type='kvm'>
  <name>instance-00000002</name>
  <uuid>$U2</uuid>
  <devices>
    <disk type='network' device='disk'>
      <source protocol='rbd' name='ephemeral-vms/${U2}_disk' index='1'>
      </source>
      <target dev='sdb' bus='scsi'/>
    </disk>
  </devices>
</domain>
@@STATS@@
Domain: 'instance-00000002'
  cpu.time=1000
  block.count=1
$(blk 0 sdb 1 1 1 1)
@@END@@
EOF
}

instance_metrics_collect $T
PROM=$T/cube_instance_metrics.prom
series() { grep "^$1{resource=\"$2\".*device=\"$3\"" $PROM ; }
val() { series "$@" | awk '{print $2}' ; }
label() { series "$1" "$2" "$3" | sed -n 's/.*[{,]volume="\([^"]*\)".*/\1/p' ; }

# 1. a volume disk names its volume, from the serial or else the source
chk "1 serial volume"        "$(label ceilometer_disk_device_read_bytes $U1 sdb)" "$VS"
chk "1 source volume"        "$(label ceilometer_disk_device_read_bytes $U1 vdc)" "$VF"
chk "1 every series labelled" "$(grep -c "device=\"sdb\",volume=\"$VS\"" $PROM)" "8"
# 2. ephemeral and config-drive disks carry no volume label, and a label never leaks
#    from one instance to the next one's disk of the same name
chk "2 ephemeral"            "$(series ceilometer_disk_device_read_bytes $U1 sda | grep -c volume=)" "0"
chk "2 config drive"         "$(series ceilometer_disk_device_read_bytes $U1 sdd | grep -c volume=)" "0"
chk "2 no leak"              "$(series ceilometer_disk_device_read_bytes $U2 sdb | grep -c volume=)" "0"
# 3. existing labels and values unchanged
chk "3 line"                 "$(series ceilometer_disk_device_read_bytes $U1 sdb)" \
    "ceilometer_disk_device_read_bytes{resource=\"$U1\",project=\"p1\",project_name=\"admin\",name=\"vm1\",device=\"sdb\",volume=\"$VS\"} 4096"
# 4. time counters: libvirt nanoseconds, cumulative
chk "4 read latency"         "$(val ceilometer_disk_device_read_latency $U1 sdb)"  "5000000000"
chk "4 write latency"        "$(val ceilometer_disk_device_write_latency $U1 sdb)" "7000000000"
chk "4 flush requests"       "$(val cube_instance_disk_flush_requests $U1 sdb)"    "40"
chk "4 flush time"           "$(val cube_instance_disk_flush_time $U1 sdb)"        "900000000"
chk "4 counters typed"       "$(grep -c '^# TYPE \(ceilometer_disk_device_\(read\|write\)_latency\|cube_instance_disk_flush_\(requests\|time\)\) counter$' $PROM)" "4"
# 5. the influx half is untouched: no volume tag on the UI's rate measurements
chk "5 influx unchanged"     "$(grep -c volume $T/lp)" "0"

rm -rf "$T"
echo "pass=$pass fail=$fail"
[ $fail -eq 0 ]
