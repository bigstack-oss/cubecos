#
# TEST - config_kafka closes log segments on the retention schedule (#2601)
#   Kafka deletes closed segments only, and rolls every 7 days by default, so
#   retention alone keeps up to a week of data.
#
# kafka.enabled=false: a control node writes the file but starts nothing.
#

fail() { echo "FAIL: $1"; exit 1; }

CONF=/opt/kafka/config/server.properties
get() { sed -n "s/^$1 *= *//p" $CONF; }

check() {
    rm -f $CONF
    : > /etc/settings.txt
    ./hex_config -vvve commit /tmp/settings.txt >/tmp/commit_kafka.log 2>&1 || true
    [ "$(get log.retention.ms)" = "300000" ] || fail "$1: log.retention.ms is '$(get log.retention.ms)'"
    [ "$(get log.roll.ms)" = "$(get log.retention.ms)" ] || fail "$1: log.roll.ms is '$(get log.roll.ms)'"
    [ "$(get log.segment.bytes)" = "$(get log.retention.bytes)" ] || fail "$1: log.segment.bytes is '$(get log.segment.bytes)'"
    echo "  ok  $1: segments close after 5 minutes or 64 MB"
}

cat >/tmp/settings.txt <<SETTINGS
cubesys.role=control-converged
net.hostname=node1
kafka.enabled=false
SETTINGS
check "single node"

cat >>/tmp/settings.txt <<SETTINGS
cubesys.ha=true
cubesys.control.addrs=10.99.99.98,10.99.99.97,10.99.99.96
SETTINGS
check "three controls"

echo "config_kafka: segment settings passed"
