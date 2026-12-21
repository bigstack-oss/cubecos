#!/bin/bash
#
# Unit test for the event reads in ../modules.pre/sdk_influx.sh and the health log lookups in
# ../modules/sdk_health.sh (#674 step 2).
#
# They read cube-cos-api's records endpoint: at the VIP first, then at each control. The
# influx_event_* commands keep printing what the influx CLI printed: its table, or JSON with
# FORMAT=json, times in ns unless VERBOSE=1.
#
# Self-contained: sources the module with curl, hex_tuning and shared_ip stubbed.
#   Run: bash test_event_records.sh   (exit 0 = pass)
#
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="$DIR/../modules.pre/sdk_influx.sh"
HEALTH="$DIR/../modules/sdk_health.sh"

T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
mkdir -p $T/bin

pass=0 fail=0
chk() { if [ "$2" = "$3" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $1: got [$2] want [$3]"; fi; }

# ---- fixture ----------------------------------------------------------------
# curl logs its URL and its -d / --data-urlencode parameters, fails for the hosts in $T/down, and
# answers $T/answer
cat > $T/bin/curl <<'EOF'
#!/bin/bash
params=""
while [ $# -gt 0 ] ; do
    case "$1" in
        -d|--data-urlencode) params+=" $2" ; shift ;;
        http://*) url=$1 ;;
    esac
    shift
done
echo "$url$params" >> $T/calls
host=${url#http://}
grep -qx "${host%%:*}" $T/down 2>/dev/null && exit 22
cat $T/answer
EOF
chmod +x $T/bin/curl
echo 'T_cubesys_controller=dc1' > $T/bin/hex_tuning
export T PATH=$T/bin:$PATH

PROG=test HEX_SDK=hex_sdk_stub SRVSTO=10 HOSTNAME=n1 FORMAT= VERBOSE=
source "$SRC"
shared_ip() { echo 10.0.0.9 ; }
CUBE_NODE_CONTROL_JSON='[{"hostname":"n1","ip":{"management":"10.0.0.1"}},{"hostname":"n2","ip":{"management":"10.0.0.2"}}]'
for fn in health_log_dump health_log_detail ; do
    b="$(awk "/^$fn\\(\\)/{p=1} p{print} p&&/^}/{exit}" "$HEALTH")"
    [ -n "$b" ] || { echo "FAIL: $fn not extracted"; exit 1; }
    eval "$b"
done
Error() { echo "Error: $*" ; exit 1 ; }

answer() { echo "{\"code\":200,\"data\":$1,\"status\":\"ok\"}" > $T/answer ; rm -f $T/calls $T/down ; }
VIP='[{"code":"4","component":"vip","description":"vip changed","detail":"10.0.0.9/24@n2","log":"","node":"n2","time":"2026-12-15T07:44:31.193Z"},
{"code":"0","component":"vip","description":"ok","detail":"","node":"n10","time":"2026-12-15T07:40:29Z"}]'

# ---- 1. where it asks, and for what -------------------------------------------
answer "$VIP"
chk "records" "$(_event_records health 2 component=vip | jq -r '.[].detail' | head -1)" "10.0.0.9/24@n2"
chk "asks at the VIP only" "$(cat $T/calls)" "http://10.0.0.9:8082/api/v1/datacenters/dc1/events/records class=health limit=2 component=vip"
answer "$VIP" ; printf '10.0.0.9\n10.0.0.1\n' > $T/down
chk "falls back to the controls" "$(_event_records health 1 | jq length)" 2
chk "in order" "$(sed -E 's#http://([0-9.]+).*#\1#' $T/calls | paste -sd' ')" "10.0.0.9 10.0.0.1 10.0.0.2"
answer "$VIP" ; printf '10.0.0.9\n10.0.0.1\n10.0.0.2\n' > $T/down
chk "nothing when none answers" "$(_event_records health 1 ; echo "rc $?")" "rc 1"

# ---- 2. the influx CLI's table and JSON ----------------------------------------
answer "$VIP"
chk "table" "$(influx_event_health vip 2 | sed 's/$/|/')" "name: health|
time                component code description node log|
----                --------- ---- ----------- ---- ---|
1797320671193000000 vip       4    vip changed n2   |
1797320429000000000 vip       0    ok          n10  |"
chk "verbose table" "$(VERBOSE=1 influx_event_health vip 2)" "name: health
time                     code component description detail         log node
----                     ---- --------- ----------- ------         --- ----
2026-12-15T07:44:31.193Z 4    vip       vip changed 10.0.0.9/24@n2     n2
2026-12-15T07:40:29Z     0    vip       ok                             n10"
chk "json" "$(FORMAT=json influx_event_health vip 2 | jq -c .)" '{"results":[{"series":[{"name":"health","columns":["time","component","code","description","node","log"],"values":[[1797320671193000000,"vip","4","vip changed","n2",""],[1797320429000000000,"vip","0","ok","n10",null]]}]}]}'
chk "verbose json" "$(VERBOSE=1 FORMAT=json influx_event_health vip 2 | jq -c '.results[].series[].values[0]')" '["2026-12-15T07:44:31.193Z","4","vip","vip changed","10.0.0.9/24@n2","","n2"]'
answer '[]'
chk "no records, table" "$(influx_event_health vip)" ""
chk "no records, json" "$(FORMAT=json influx_event_health vip | jq -c .)" '{"results":[{}]}'

# ---- 3. each class's arguments ---------------------------------------------------
hex_sdk_stub() { printf 'ceph: on\nvip: on\n' ; }
answer '[]' ; influx_event_health
chk "health, every component" "$(awk '{print $2, $3, $4}' $T/calls | paste -sd'|')" "class=health limit=10 component=ceph|class=health limit=10 component=vip"
for args in "|class=system limit=10" "3|class=system limit=3" "NET|class=system limit=10 category=NET" "NET 2|class=system limit=2 category=NET" ; do
    answer '[]' ; influx_event_system ${args%%|*}
    chk "system ${args%%|*}" "$(cut -d' ' -f2- $T/calls)" "${args#*|}"
done
answer '[]' ; influx_event_audit bash 2
chk "audit bash 2" "$(cut -d' ' -f2- $T/calls)" "class=audit limit=2 pcmd=bash"
answer '[{"category":"NET","message":"m","time":"2026-12-15T07:40:29Z"},{"host":"n1","message":"m2","time":"2026-12-15T07:40:28Z"}]'
chk "system without a category shows every field" "$(influx_event_system | sed -n 2p)" "time                category host message"

# ---- 4. the health log lookups -----------------------------------------------------
answer '[{"description":"ok","detail":"","log":"","time":"2026-12-15T07:44:31Z"},{"description":"down","detail":"a;b","log":"s3://log/ceph-1","time":"2026-12-15T07:40:29Z"},{"description":"down","detail":"c","log":"s3://log/ceph-2","time":"2026-12-15T07:30:29Z"}]'
chk "detail of the 2nd last" "$(health_log_detail ceph 2 | sed 's/.* - //')" "a
b"
chk "its date" "$(health_log_detail ceph 2 | head -1)" "$(date -d 2026-12-15T07:40:29Z) - a"
chk "detail as json" "$(FORMAT=json health_log_detail ceph 2 | jq -c .)" '{"results":[{"series":[{"name":"health","columns":["time","detail"],"values":[[1797320429000000000,"a;b"]]}]}]}'
chk "fewer records than asked" "$(health_log_detail ceph 4)" ""
hex_sdk_stub() { echo "$3" > $T/dumped ; }
health_log_dump ceph 2 >/dev/null 2>&1
chk "dump takes the 2nd last log" "$(cat $T/dumped)" "s3://log/ceph-2"

echo "pass=$pass fail=$fail"; [ $fail -eq 0 ]
