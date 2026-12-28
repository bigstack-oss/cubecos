#!/bin/bash
#
# Unit test for alert_smtp_delivery_check (../modules/sdk_alert.sh).
#
# Alertmanager counts the alert mails it could not send
# (alertmanager_notifications_failed_total, integration email) and logs why, so
# this check is the one place the failure becomes an event. It must fire once
# when the count starts growing, stay silent while it keeps growing (every failed
# alert adds to it, and an event per failure would bury the table), and report
# recovery only after a quiet period. A restarted Alertmanager counts from 0.
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
M="$DIR/../modules/sdk_alert.sh"

b="$(awk '/^alert_smtp_delivery_check\(\)/{p=1} p{print} p&&/^}/{exit}' "$M")"
[ -n "$b" ] || { echo "FAIL: alert_smtp_delivery_check not extracted"; exit 1; }
eval "$b"

pass=0 fail=0
chk(){ if [ "$2" = "$3" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $1: got [$2] want [$3]"; fi; }

T=$(mktemp -d)
ALERT_SMTP_STATE=$T/state/alert_smtp_delivery
ALERT_SMTP_QUIET=1800
HOSTNAME=cc1
EV=$T/events
hex_log_event(){ echo "$@" >> $EV; }
ALERT_SMTP_HEX_LOG_EVENT=hex_log_event

# what the local Alertmanager serves: the failed count per reason, other integrations beside it
EMAIL=0 OTHER=0 UP=1
metrics(){
    [ $UP -eq 1 ] || return 7
    echo '# HELP alertmanager_notifications_failed_total The total number of failed notifications.'
    echo "alertmanager_notifications_failed_total{integration=\"email\",reason=\"other\"} $EMAIL"
    echo 'alertmanager_notifications_failed_total{integration="email",reason="clientError"} 0'
    echo "alertmanager_notifications_failed_total{integration=\"slack\",reason=\"other\"} $OTHER"
    echo "alertmanager_notifications_total{integration=\"email\"} 9"
}
LOG=$T/journal
ALERT_SMTP_METRICS_CMD=metrics
ALERT_SMTP_LOG_CMD="cat $LOG"
# Alertmanager's slog line for a failed attempt
smtp_err(){ echo 'time=2026-12-24T01:02:03.000Z level=WARN source=notify.go:870 msg="Notify attempt failed, will retry later" component=dispatcher receiver=email-0 integration=email[0] aggrGroup="{}" attempts=1 err="establish connection to server: send AUTH command: 535 Authentication block"' >> $LOG; }
# pretend the last failure was long enough ago
age(){ sed -i.bak "s/^last=.*/last=$(( $(date +%s) - $1 ))/" $ALERT_SMTP_STATE; }
run(){ : > $EV; alert_smtp_delivery_check; }

UP=0
run
chk "no alertmanager: no-op"     "$(grep -c . $EV)"                 "0"
chk "no alertmanager: no state"  "$([ -f $ALERT_SMTP_STATE ] && echo y || echo n)" "n"
UP=1

# failures already counted at first run predate the check
EMAIL=3
run
chk "first run: baseline only"   "$(grep -c . $EV)"                 "0"

OTHER=4
run
chk "other integration ignored"  "$(grep -c . $EV)"                 "0"

EMAIL=5; smtp_err
run
chk "failure fires"              "$(grep -c SRV00004E $EV)"         "1"
chk "host carried"               "$(grep -c 'host=cc1' $EV)"        "1"
chk "count carried"              "$(grep -c 'errors=2' $EV)"        "1"
chk "error is tag-safe"          "$(grep -c 'error=establish_connection_to_server:_send_AUTH_command:_535_Authentication_block' $EV)" "1"
chk "category carried"           "$(grep -c 'SRV00004E .*category=service,' $EV)" "1"

EMAIL=6
run
chk "no repeat while failing"    "$(grep -c . $EV)"                 "0"

run; age 600; run
chk "no recovery before quiet"   "$(grep -c . $EV)"                 "0"

age 1800; run
chk "recovery after quiet"       "$(grep -c SRV00005I $EV)"         "1"
chk "recovery category carried"  "$(grep -c 'SRV00005I .*category=service,' $EV)" "1"
run
chk "recovery once"              "$(grep -c . $EV)"                 "0"

EMAIL=7
run
chk "re-arms after recovery"     "$(grep -c SRV00004E $EV)"         "1"

# a failure while failing restarts the quiet period
age 1700; EMAIL=8; run; age 600; run
chk "new failure resets quiet"   "$(grep -c . $EV)"                 "0"
age 1800; run
chk "then recovers"              "$(grep -c SRV00005I $EV)"         "1"

# restarted: the count starts again from 0, and its new failures still count
EMAIL=0; run
chk "restart: drop is no event"  "$(grep -c . $EV)"                 "0"
EMAIL=2; run
chk "restart: failures re-read"  "$(grep -c 'SRV00004E .*errors=2' $EV)" "1"
age 1800; run

# no reason logged: unknown
: > $LOG; rm -f $ALERT_SMTP_STATE; run
EMAIL=3; run
chk "no logged reason: unknown"  "$(grep -c 'error=unknown$' $EV)" "1"

# a garbled state file must not break the check
printf 'failed=abc\nstate=failing\nlast=\n' > $ALERT_SMTP_STATE
run
chk "garbled state tolerated"    "$(grep -c . $EV)"                 "0"
chk "state rewritten"            "$(grep -c '^failed=3$' $ALERT_SMTP_STATE)" "1"

rm -rf $T
echo "pass=$pass fail=$fail"; [ $fail -eq 0 ]
