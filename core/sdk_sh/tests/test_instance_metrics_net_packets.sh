#!/bin/bash
#
# Unit test for the vNIC counters in instance_metrics_collect (../modules/sdk_instance.sh).
#
# Each vNIC's libvirt rx/tx byte and packet counters go to the textfile as they are, labelled with
# the device, so a rate is Prometheus's to take. Until #767 the inbound packet rate also went to
# InfluxDB as vm.net.in_packets_sec for CubeCMP (#2328), through Kapacitor.
#
# Self-contained: sources the module (functions only) and stubs libvirt.
#   Run: bash test_instance_metrics_net_packets.sh   (exit 0 = pass)
#
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="$DIR/../modules/sdk_instance.sh"
T=$(mktemp -d)

PROG=test source "$SRC"
type instance_metrics_collect >/dev/null 2>&1 || { echo "FAIL: instance_metrics_collect not loaded"; exit 1; }

pass=0 fail=0
chk() { if [ "$2" = "$3" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $1: got [$2] want [$3]"; fi; }

# ---- fixture ---------------------------------------------------------------
virsh() { :; }
MakeTemp() { mktemp -p "$T" ; }
RemoveTempFiles() { :; }
_instance_l3_collect() { :; }

U1=11111111-1111-1111-1111-111111111111   # two vNICs
U2=22222222-2222-2222-2222-222222222222   # one vNIC
domain() {   # uuid name net-stats
    cat <<EOF
<domain type='kvm'>
  <name>instance-$2</name>
  <uuid>$1</uuid>
  <metadata>
    <nova:instance xmlns:nova="http://openstack.org/xmlns/libvirt/nova/1.1">
      <nova:name>$2</nova:name>
      <nova:flavor name="t2.medium">
        <nova:vcpus>2</nova:vcpus>
      </nova:flavor>
      <nova:owner>
        <nova:project uuid="p1">admin</nova:project>
      </nova:owner>
    </nova:instance>
  </metadata>
</domain>
@@STATS@@
Domain: 'instance-$2'
  cpu.time=90000000000000
$3
@@END@@
EOF
}
nic() {   # index name rx.bytes rx.pkts tx.bytes tx.pkts
    printf '  net.%s.name=%s\n  net.%s.rx.bytes=%s\n  net.%s.rx.pkts=%s\n  net.%s.tx.bytes=%s\n  net.%s.tx.pkts=%s\n' \
           $1 $2 $1 $3 $1 $4 $1 $5 $1 $6
}
_instance_metrics_dump() {
    domain $U1 vm1 "  net.count=2
$(nic 0 tapaaaa 64000 1500 32000 700)
$(nic 1 tapbbbb 9000 300 0 0)"
    domain $U2 vm2 "  net.count=1
$(nic 0 tapcccc 5000 70 4000 60)"
}

instance_metrics_collect $T
PROM=$T/cube_instance_metrics.prom
val() { grep "^$1{resource=\"$2\".*,device=\"$3\"} " $PROM | awk '{print $2}' ; }

# 1. every counter of every vNIC, as libvirt reports it
chk "1 rx bytes"       "$(val ceilometer_network_incoming_bytes $U1 tapaaaa)" "64000"
chk "1 rx packets"     "$(val ceilometer_network_incoming_packets $U1 tapaaaa)" "1500"
chk "1 tx bytes"       "$(val ceilometer_network_outgoing_bytes $U1 tapaaaa)" "32000"
chk "1 tx packets"     "$(val ceilometer_network_outgoing_packets $U1 tapaaaa)" "700"
chk "1 second vNIC"    "$(val ceilometer_network_incoming_packets $U1 tapbbbb)" "300"
chk "1 other VM"       "$(val ceilometer_network_incoming_packets $U2 tapcccc)" "70"
# 2. labelled like the other series
chk "2 line"           "$(grep "^ceilometer_network_incoming_packets{resource=\"$U1\".*device=\"tapaaaa\"" $PROM)" \
    "ceilometer_network_incoming_packets{resource=\"$U1\",project=\"p1\",project_name=\"admin\",name=\"vm1\",device=\"tapaaaa\"} 1500"
# 3. declared once each, as counters
chk "3 TYPE"           "$(grep -c '^# TYPE ceilometer_network_\(incoming\|outgoing\)_\(bytes\|packets\) counter$' $PROM)" "4"
# 4. nothing on stdout: the influx half is gone (#767)
chk "4 stdout"         "$(instance_metrics_collect $T)" ""

rm -rf "$T"
echo "pass=$pass fail=$fail"
[ $fail -eq 0 ]
