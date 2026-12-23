#!/bin/bash
#
# Unit test for storage_usage_get (../modules/sdk_storage.sh).
#
# This is what the hex_cli command reads. It answers from Prometheus, as the dashboards do, rather
# than collecting live, so the CLI and the GUI can never disagree -- and it reports the sample age,
# because a 15-minute sampler with no timestamp looks like a broken feature.
#
# With no argument it answers the per-pool question: ceph's pools from ceph_pool_*, every other
# backend's from the collector's textfile. With an instance id it answers that VM's, joining the
# disk series with the guest's. Of two nodes' textfiles only the newest counts.
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
M="$DIR/../modules/sdk_storage.sh"

for fn in _storage_usage_series storage_usage_get ; do
    b="$(awk "/^$fn\\(\\)/{p=1} p{print} p&&/^}/{exit}" "$M")"
    [ -n "$b" ] || { echo "FAIL: $fn not extracted"; exit 1; }
    eval "$b"
done
FORMAT=pretty

pass=0 fail=0
chk(){ if [ "$2" = "$3" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $1: got [$2] want [$3]"; fi; }

Q=$(mktemp)
# series: <name> <instance> <value> [<label>=<value> ...]
s(){ local n=$1 i=$2 v=$3 ; shift 3 ; printf '%s\n' "$@" | grep . | jq -R 'split("=") | {(.[0]): .[1]}' | \
     jq -s -c --arg n "$n" --arg i "$i" --arg v "$v" '{metric: ((add // {}) + {__name__: $n, instance: $i}), value: [1797320800.5, $v]}' ; }
disk(){ for m in allocated:$4 provisioned:$5 snapshot:$6 ; do s cube_storage_disk_${m%%:*}_bytes $1 ${m#*:} pool=$2 kind=$3 disk_id=$7 resource=vm-1 ; done ; }
POOL_SERIES=$( { disk cc1 cinder-volumes volume 25 111 5 volume-a      # cc1 owned the VIP before
                 disk cc2 cinder-volumes volume 25 100 5 volume-a
                 disk cc2 cinder-volumes volume 30 400 0 volume-b
                 for m in raw_used:300 stored:100 capacity:1e3 provisioned:500 replication_factor:3 ; do
                     case $m in replication*) n=cube_storage_pool_${m%%:*} ;; *) n=cube_storage_pool_${m%%:*}_bytes ;; esac
                     s $n cc2 ${m#*:} backend=nfs1 pool=share backend_type=nfs ; done
                 s cube_storage_pool_provisioned_bytes cc2 0 backend=ceph pool=cube@ceph#ceph backend_type=cinder ; } | jq -s -c . )
VM_SERIES=$( { echo "$POOL_SERIES" | jq -c '.[] | select(.metric.disk_id)'
               # the count is the collector's: the per-mountpoint series leave out filesystems under the floor
               s cube_instance_guest_used_bytes cc2 40 resource=vm-1 ; s cube_instance_guest_total_bytes cc2 100 resource=vm-1
               s cube_instance_guest_filesystems cc2 2 resource=vm-1 ; } | jq -s -c . )
_storage_usage_promql(){
    echo "$1" >> "$Q"
    case "$1" in
    node_textfile_mtime_seconds*) echo "[$(s node_textfile_mtime_seconds cc1 1797233455),$(s node_textfile_mtime_seconds cc2 1797320740)]" ;;
    *timestamp*) echo '[{"metric":{},"value":[1797320800.5,"1797320790.123"]}]' ;;
    *resource=*) echo "$VM_SERIES" ;;
    *) echo "$POOL_SERIES" ;;
    esac
}
storage_usage_ceph_pools(){ echo '{"scope":"pool","backend":"CubeStorage","backend_type":"ceph","pool":"cinder-volumes","capacity_bytes":1000,"stored_bytes":100,"raw_used_bytes":300,"provisioned_bytes":null,"replication_factor":3,"reduction_ratio":null}'
                            echo '{"scope":"pool","backend":"CubeStorage","backend_type":"ceph","pool":"k8s-volumes","capacity_bytes":900,"stored_bytes":0,"raw_used_bytes":0,"provisioned_bytes":null,"replication_factor":3,"reduction_ratio":1.5}' ; }

chk "pools" "$(storage_usage_get)" "CubeStorage/cinder-volumes  stored=100  raw=300  capacity=1000  provisioned=500  repl=3  reduction=n/a  sampled=2026-12-15T07:46:30Z
CubeStorage/k8s-volumes  stored=0  raw=0  capacity=900  provisioned=0  repl=3  reduction=1.5  sampled=2026-12-15T07:46:30Z
nfs1/share  stored=100  raw=300  capacity=1000  provisioned=500  repl=3  reduction=n/a  sampled=2026-12-15T07:45:40Z"
chk "instance" "$(storage_usage_get vm-1)" "cinder-volumes/volume  provisioned=100  allocated=25  snapshots=5  sampled=2026-12-15T07:45:40Z
cinder-volumes/volume  provisioned=400  allocated=30  snapshots=0  sampled=2026-12-15T07:45:40Z
guest-fs  used=40  total=100  filesystems=2  sampled=2026-12-15T07:45:40Z"
chk "asks for the instance" "$(grep -c 'resource="vm-1"' "$Q")" "1"

FORMAT=json
chk "pools as json" "$(storage_usage_get | jq -c '.[0]')" '{"backend":"CubeStorage","pool":"cinder-volumes","rawUsedBytes":300,"storedBytes":100,"capacityBytes":1000,"provisionedBytes":500,"replicationFactor":3,"reductionRatio":null,"thinRatio":5,"sampledAt":"2026-12-15T07:46:30Z"}'
chk "instance as json" "$(storage_usage_get vm-1 | jq -c '[.instanceId, .disks[1], .guest]')" '["vm-1",{"pool":"cinder-volumes","kind":"volume","allocatedBytes":30,"provisionedBytes":400,"snapshotBytes":0,"sampledAt":"2026-12-15T07:45:40Z"},{"usedBytes":40,"totalBytes":100,"fsCount":2,"sampledAt":"2026-12-15T07:45:40Z"}]'

# an instance the collector has no row for, and a Prometheus that does not answer
_storage_usage_promql(){ echo '[]'; }
chk "unknown instance" "$(storage_usage_get vm-9)" '{"instanceId":"vm-9","disks":[],"guest":null}'
_storage_usage_promql(){ :; }
chk "no prometheus" "$(storage_usage_get vm-1)" '{"instanceId":"vm-1","disks":[],"guest":null}'
chk "no prometheus, pools from ceph df" "$(storage_usage_get | jq length)" "2"

rm -f "$Q"
echo "pass=$pass fail=$fail"; [ $fail -eq 0 ]
