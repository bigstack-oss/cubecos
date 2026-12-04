#!/bin/bash
#
# Unit test for the event ingest writes in ../modules.pre/sdk_influx.sh (#674 step 1).
#
# influx_event keeps its InfluxDB write and also posts each inserted line, stamped with the time of
# the call, to cube-cos-api's ingest in the background. A line the ingest could not take (not
# reached, 5xx) goes to a spool, which is flushed in chunks after the next line that gets through; a
# refused line (4xx) is dropped. A caller that cannot read the credential skips the ingest.
#
# Self-contained: sources the module with curl, hex_tuning, shared_ip and _influx stubbed, and the
# spool and credential moved into a temp dir.
#   Run: bash test_event_ingest.sh   (exit 0 = pass)
#
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="$DIR/../modules.pre/sdk_influx.sh"

T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
mkdir -p $T/bin

pass=0 fail=0
chk() { if [ "$2" = "$3" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $1: got [$2] want [$3]"; fi; }

# ---- fixture ----------------------------------------------------------------
# curl answers with the first status left in $T/statuses (the last one repeats), and keeps each
# call's arguments and body as $T/call.<n> and $T/body.<n>.
cat > $T/bin/curl <<'EOF'
#!/bin/bash
n=$(( $(cat $T/calls 2>/dev/null || echo 0) + 1 )) ; echo $n > $T/calls
echo "$*" > $T/call.$n
cat > $T/body.$n
s=$(head -1 $T/statuses)
[ $(wc -l < $T/statuses) -gt 1 ] && sed -i 1d $T/statuses
printf '%s' "$s"
EOF
chmod +x $T/bin/curl
echo 'T_cubesys_controller=$CONTROLLER' > $T/bin/hex_tuning
export T PATH=$T/bin:$PATH CONTROLLER=dc1

PROG=test
source "$SRC"
EVENT_INGEST_CURL=$T/ingest.curl
EVENT_SPOOL_DIR=$T/spool
EVENT_SPOOL=$EVENT_SPOOL_DIR/events.lp
_influx() { echo "$*" >> $T/influx ; return ${INFLUX_RC:-0} ; }
shared_ip() { echo 10.0.0.9 ; }
HOSTNAME=n1

reset() { rm -rf $T/spool $T/calls $T/call.* $T/body.* $T/influx ; printf '%s\n' "$@" > $T/statuses ; }
calls() { cat $T/calls 2>/dev/null || echo 0 ; }
spooled() { cat $EVENT_SPOOL 2>/dev/null | wc -l ; }
stamped() { [[ "$1" =~ ^"$2 "[0-9]{16}$ ]] && echo yes || echo "no: $1" ; }
echo 'user = "hex_sdk:x"' > $T/ingest.curl

# ---- 1. a query goes to InfluxDB only, and keeps its status ------------------
reset 204
INFLUX_RC=3 influx_event "select * from audit limit 1" ; rc=$? ; wait
chk "query status" "$rc" 3
chk "query reaches InfluxDB" "$(cat $T/influx)" "events select * from audit limit 1"
chk "query not posted" "$(calls)" 0

# ---- 2. an insert also goes to the ingest, with the call's time --------------
reset 204
influx_event 'insert audit,node=n1,usr=root cmd="x y",pid=1i' ; rc=$? ; wait
chk "insert status" "$rc" 0
chk "insert reaches InfluxDB" "$(cat $T/influx)" 'events insert audit,node=n1,usr=root cmd="x y",pid=1i'
chk "insert posted once" "$(calls)" 1
chk "posted line has a microsecond stamp" "$(stamped "$(cat $T/body.1)" 'audit,node=n1,usr=root cmd="x y",pid=1i')" yes
chk "url" "$(grep -o 'http://[^ ]*' $T/call.1)" "http://10.0.0.9:8082/api/v1/datacenters/dc1/events?precision=u"
chk "credential from the curl config" "$(grep -c -- "-K $T/ingest.curl" $T/call.1)" 1
chk "nothing spooled" "$(spooled)" 0

# a stamp taken now falls between the two around the call
reset 204
a=${EPOCHREALTIME//[!0-9]/} ; influx_event 'insert health,component=x,node=n1,code=0 description="d"' ; b=${EPOCHREALTIME//[!0-9]/} ; wait
s=$(awk '{print $NF}' $T/body.1)
chk "stamp is the call's time" "$([ $s -ge $a -a $s -le $b ] && echo yes || echo "no: $a $s $b")" yes

# no cubesys.controller (a single node): the datacenter is the hostname
reset 204
CONTROLLER= influx_event 'insert audit,node=n1 cmd="x"' ; wait
chk "datacenter falls back to the hostname" "$(grep -o 'datacenters/[^/]*' $T/call.1)" "datacenters/n1"

# ---- 3. Quiet's eval splits the line: neither side gets a whole line --------
reset 204
influx_event insert 'health,component=x,node=n1,code=0' 'description=repairing' ; wait
chk "split insert not posted" "$(calls)" 0

# ---- 4. not reached or 5xx: spooled; 4xx: dropped -----------------------------
reset 000 503 400
influx_event 'insert audit,node=n1 cmd="a"' ; wait
influx_event 'insert audit,node=n1 cmd="b"' ; wait
influx_event 'insert audit,node=n1 cmd="c"' ; wait
chk "three posts" "$(calls)" 3
chk "000 and 503 spooled, 400 dropped" "$(spooled)" 2
chk "spooled line keeps its stamp" "$(stamped "$(head -1 $EVENT_SPOOL)" 'audit,node=n1 cmd="a"')" yes
chk "spool readable by its owner only" "$(stat -c %a $EVENT_SPOOL_DIR)" 700

# ---- 5. the next line that gets through flushes the spool --------------------
printf '204\n' > $T/statuses
influx_event 'insert audit,node=n1 cmd="d"' ; wait
chk "line, then the spool" "$(calls)" 5
chk "spool posted as one body" "$(cut -d' ' -f2 $T/body.5 | paste -sd' ')" 'cmd="a" cmd="b"'
chk "spool gone" "$(ls $EVENT_SPOOL_DIR | grep -c 'events.lp$\|sending$')" 0

# ---- 6. a big spool goes in chunks; a failed chunk waits for the next flush --
reset 204 204 503 204
mkdir -p -m 0700 $EVENT_SPOOL_DIR
for i in $(seq 2500) ; do echo "audit,node=n1 cmd=\"s$i\" $i" ; done > $EVENT_SPOOL
influx_event 'insert audit,node=n1 cmd="e"' ; wait
chk "line, chunk 1, chunk 2 fails" "$(calls)" 3
chk "chunk 1 is 1000 lines" "$(wc -l < $T/body.2)" 1000
chk "1500 lines left aside" "$(wc -l < $EVENT_SPOOL.sending)" 1500
chk "left aside from chunk 2 on" "$(head -1 $EVENT_SPOOL.sending)" 'audit,node=n1 cmd="s1001" 1001'
printf '000\n' > $T/statuses
influx_event 'insert audit,node=n1 cmd="f"' ; wait
chk "a line spooled meanwhile starts a new spool" "$(spooled)" 1
printf '204\n' > $T/statuses
influx_event 'insert audit,node=n1 cmd="g"' ; wait
chk "the next flush finishes what was aside" "$(wc -l < $T/body.6)$(wc -l < $T/body.7)" "1000500"
chk "nothing aside" "$(ls $EVENT_SPOOL_DIR | grep -c 'sending$')" 0
chk "the new spool waits for the next flush" "$(spooled)" 1
influx_event 'insert audit,node=n1 cmd="h"' ; wait
chk "then it goes" "$(spooled)/$(cut -d' ' -f2 $T/body.9)" '0/cmd="f"'

# ---- 7. the spool stops growing at EVENT_SPOOL_MAX ----------------------------
reset 000
EVENT_SPOOL_MAX=100
for i in 1 2 3 4 ; do influx_event "insert audit,node=n1 cmd=\"$i-0123456789\"" ; wait ; done
chk "spool capped, oldest kept" "$(spooled)/$(head -1 $EVENT_SPOOL | cut -d' ' -f2)" '2/cmd="1-0123456789"'
EVENT_SPOOL_MAX=$((8 * 1024 * 1024))

# ---- 8. no credential yet (first boot): spooled without a post ----------------
reset 204
mv $T/ingest.curl $T/ingest.curl.off
influx_event 'insert audit,node=n1 cmd="boot"' ; wait
chk "no post" "$(calls)" 0
chk "spooled" "$(spooled)" 1
mv $T/ingest.curl.off $T/ingest.curl

# ---- 9. a caller that cannot read the credential skips the ingest -------------
if [ $EUID -ne 0 ] ; then
    reset 204
    chmod 000 $T/ingest.curl
    influx_event 'insert audit,node=n1,usr=admin cmd="x"' ; wait
    chk "unreadable credential: no post" "$(calls)" 0
    chk "unreadable credential: no spool" "$(spooled)" 0
    chk "unreadable credential: InfluxDB still written" "$(wc -l < $T/influx)" 1
    chmod 600 $T/ingest.curl
fi

echo "pass=$pass fail=$fail"
[ $fail -eq 0 ]
