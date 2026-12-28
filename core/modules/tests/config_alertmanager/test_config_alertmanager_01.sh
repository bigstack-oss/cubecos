#
# TEST - config_alertmanager renders the alert settings and triggers (#767)
#   1. receivers: one per destination of an enabled trigger; a disabled trigger, a trigger whose
#      match is not supported and a Slack URL missing from the settings add none
#   2. routes: a destination's triggers are the children of one node, so it gets an alert once
#   3. the matches: bare and parenthesized OR-lists, AND, name(), the instance-events topic
#   4. TLS: opportunistic, mandatory and none; authentication on and off; no sender, no mail
#   5. the prefix, the webhooks, the cluster flags, the alert checker, the config's mode
#   6. a commit that changes nothing rewrites nothing
#   7. amtool check-config accepts the result, where amtool is installed
#
# Each case seeds /etc/settings.txt as the committed side, so the diff hex_config sees is exactly
# the one the case names.
#

CONF=/etc/prometheus/alertmanager.yml
ARGS=/etc/default/prometheus-alertmanager
PREFIX=/etc/prometheus/alertmanager/prefix.tmpl
CHECKER=/etc/systemd/system/alert-checker.service
TIMER=/etc/systemd/system/alert-checker.timer

fail() { echo "FAIL: $1"; exit 1; }

# the lines of the route node of a receiver: from its parent "- receiver: 'null'" down to the
# next destination node
node() { awk -v r="$1" '
    /^    - receiver: / { if (blk ~ ("receiver: \x27" r "\x27")) printf "%s", blk; blk = "" }
    /^    - receiver: |^      / { blk = blk $0 "\n"; next }
    { if (blk ~ ("receiver: \x27" r "\x27")) printf "%s", blk; blk = "" }
    END { if (blk ~ ("receiver: \x27" r "\x27")) printf "%s", blk }' $CONF; }
children() { node "$1" | grep -c "^      - receiver: '$1'$" || true; }

BASE="cubesys.role=control
cubesys.control.addrs=10.99.99.1,10.99.99.2,10.99.99.3
cubesys.ha=true
cubesys.controller=cc1
cubesys.seed=testseed
net.hostname=cc1"

SLACK=https://hooks.slack.com/services/TFAKE/BFAKE/notreal

SENDER="alertmanager.setting.titlePrefix=Lab767 {{x}} \"q\"
alertmanager.setting.sender.email.host=10.32.21.135
alertmanager.setting.sender.email.port=2587
alertmanager.setting.sender.email.username=cube-alert
alertmanager.setting.sender.email.password=pw-not-real
alertmanager.setting.sender.email.from=cube@example.test
alertmanager.setting.sender.email.auth=true
alertmanager.setting.sender.email.tls=opportunistic
alertmanager.setting.receiver.slacks.0.url=$SLACK
alertmanager.setting.receiver.slacks.0.channel=alerts"

# as translate_alert_resp writes them: the match in double quotes, its own doubled
TRIGGERS="alertmanager.resp.0.name=admin-notify
alertmanager.resp.0.enabled=true
alertmanager.resp.0.topic=events
alertmanager.resp.0.match=\"\"\"severity\"\" == 'W' OR \"\"severity\"\" == 'E' OR \"\"severity\"\" == 'C'\"
alertmanager.resp.0.responses.emails.0.address=a@example.test
alertmanager.resp.0.responses.slacks.0.url=$SLACK
alertmanager.resp.1.name=instance-notify
alertmanager.resp.1.enabled=true
alertmanager.resp.1.topic=instance-events
alertmanager.resp.1.match=\"\"\"severity\"\" == 'W' OR \"\"severity\"\" == 'C'\"
alertmanager.resp.1.responses.emails.0.address=a@example.test
alertmanager.resp.1.responses.emails.1.address=b@example.test
alertmanager.resp.1.responses.slacks.0.url=$SLACK
alertmanager.resp.2.name=custom
alertmanager.resp.2.enabled=true
alertmanager.resp.2.topic=events
alertmanager.resp.2.match=\"(name() == 'host' OR name() == 'system') AND (\"\"key\"\" == 'CPU00002W' OR \"\"category\"\" == 'MEM') AND (\"\"severity\"\" == 'W')\"
alertmanager.resp.2.responses.emails.0.address=b@example.test
alertmanager.resp.2.responses.slacks.0.url=https://hooks.slack.com/services/TOTHER/B/notinsettings
alertmanager.resp.2.responses.execs.shells.0.name=fix it
alertmanager.resp.3.name=unsupported
alertmanager.resp.3.enabled=true
alertmanager.resp.3.topic=events
alertmanager.resp.3.match=\"\"\"severity\"\" != 'W'\"
alertmanager.resp.3.responses.emails.0.address=c@example.test
alertmanager.resp.4.name=off
alertmanager.resp.4.enabled=false
alertmanager.resp.4.topic=events
alertmanager.resp.4.match=
alertmanager.resp.4.responses.emails.0.address=d@example.test"

# $1 = case name, $2 = committed settings, $3 = new settings
run_case() {
    printf '%s\n' "$2" > /etc/settings.txt
    printf '%s\n' "$3" > /tmp/settings.txt
    # non-zero exit is not a failure here: only the module under test is linked
    ./hex_config -vvve commit /tmp/settings.txt >/tmp/commit_alertmanager_$1.log 2>&1 || true
}

# ---- 1-3. the full settings ----
rm -f $CONF $ARGS $PREFIX
run_case full "" "$BASE
$SENDER
$TRIGGERS
alertmanager.check.enabled=true
alertmanager.check.eventid=SYS00002W
alertmanager.check.interval=30m
alertmanager.extra.prefix=Site"
[ -f $CONF ] || fail "full: $CONF was not written"

for r in email-0 email-1 slack-0 exec-0; do
    grep -q "^- name: '$r'$" $CONF || fail "full: receiver $r missing"
done
grep -q "^- name: 'email-2'$" $CONF && fail "full: a third email receiver (c@ of an unsupported match, or d@ of a disabled trigger)"
grep -q "^- name: 'slack-1'$" $CONF && fail "full: a Slack URL missing from the settings got a receiver"
grep -q "c@example.test\|d@example.test" $CONF && fail "full: an unsupported or disabled trigger's address is rendered"
grep -q "notinsettings" $CONF && fail "full: the unknown Slack URL is rendered"
grep -q "  - to: 'a@example.test'" $CONF || fail "full: email-0 is not a@"
echo "  ok  receivers          -> email-0 a@, email-1 b@, slack-0, exec-0; nothing else"

[ "$(children email-0)" = 2 ] || fail "full: email-0 has $(children email-0) trigger routes, want 2 (admin-notify, instance-notify)"
[ "$(children email-1)" = 3 ] || fail "full: email-1 has $(children email-1) trigger routes, want 3 (instance-notify, custom x2)"
[ "$(children slack-0)" = 2 ] || fail "full: slack-0 has $(children slack-0) trigger routes, want 2"
[ "$(children exec-0)" = 2 ] || fail "full: exec-0 has $(children exec-0) trigger routes, want 2 (custom x2)"
node email-0 | grep -q "^      continue: true$" || fail "full: the destination node does not continue"
node email-0 | grep -q "^        continue:" && fail "full: a trigger route continues, so a destination could get an alert twice"
node email-0 | grep -q "matchers: \['key!~\"SRV00004E|SRV00005I\"'\]" || fail "full: email node does not leave out the SMTP delivery events"
node slack-0 | grep -q "SRV00004E" && fail "full: the Slack node leaves out the SMTP delivery events"
echo "  ok  routes             -> one node per destination, a child per trigger match, no child continues"

node email-0 | grep -q "^        - 'severity=~\"W|E|C\"'$" || fail "full: admin-notify's bare OR-list"
node email-0 | grep -A1 "^        - 'alert_type=\"instance\"'$" | grep -q "^        - 'severity=~\"W|C\"'$" \
    || fail "full: instance-notify's topic and match"
node email-1 | grep -q "^        - 'key=\"CPU00002W\"'$" || fail "full: custom's key alternative"
node email-1 | grep -q "^        - 'category=\"MEM\"'$" || fail "full: custom's category alternative"
[ "$(node email-1 | grep -c "^        - 'alert_type=~\"host|system\"'$")" = 2 ] || fail "full: name() is not alert_type in both alternatives"
[ "$(node email-1 | grep -c "^        - 'severity=\"W\"'$")" = 2 ] || fail "full: custom's severity is not in both alternatives"
grep -q "alert trigger unsupported skipped" /tmp/commit_alertmanager_full.log || fail "full: the unsupported match was not reported"
echo "  ok  matches            -> OR-lists, AND, name(), topic; != refused and logged"

grep -A3 "  - to: 'a@example.test'" $CONF | grep -q "smarthost: '10.32.21.135:2587'" || fail "full: smarthost"
grep -q "^    auth_username: 'cube-alert'$" $CONF || fail "full: auth on, no username"
grep -q "^    require_tls: false$" $CONF || fail "opportunistic: require_tls is not false"
grep -q "^    opportunistic_tls: true$" $CONF || fail "opportunistic: no opportunistic_tls"
grep -q "^      insecure_skip_verify: true$" $CONF || fail "opportunistic: the certificate is verified"
grep -q "^      Subject: '{{ template \"cube.subject\" . }}'$" $CONF || fail "full: the subject template"
echo "  ok  opportunistic      -> STARTTLS when offered, any certificate, auth"

grep -q "^    channel: '#alerts'$" $CONF || fail "full: Slack channel"
grep -q "^    username: 'CubeAlertBot'$" $CONF || fail "full: Slack default username"
grep -q "^  - url: 'http://10.99.99.99:8082/api/v1/datacenters/cc1/events/alerts'$" $CONF || fail "full: records webhook URL"
grep -q "^  - url: 'http://10.99.99.99:8082/api/v1/datacenters/cc1/events/alerts/exec?type=shell&name=fix%20it&prefix=Site%20-%20Lab767%20%7B%7Bx%7D%7D%20%22q%22'$" $CONF \
    || fail "full: exec webhook URL"
[ "$(grep -c "^        username: 'alertmanager'$" $CONF)" = 2 ] || fail "full: the webhooks do not sign in as alertmanager"
grep -A2 "matchers: \['kind=\"threshold\"'\]" $CONF | grep -q "repeat_interval: 1h" || fail "full: threshold route"
grep -B1 "matchers: \['kind=\"latch\"'\]" $CONF | grep -q "receiver: 'null'" || fail "full: latch route"
grep -q "{{ \"Site - Lab767 {{x}} \\\\\"q\\\\\"\" }}" $PREFIX || fail "full: prefix ($(cat $PREFIX))"
[ "$(stat -c '%a %G' $CONF)" = "640 prometheus" ] || fail "full: $CONF is $(stat -c '%a %G' $CONF)"
echo "  ok  webhooks, Slack, prefix, mode"

grep -q -- "--web.listen-address=127.0.0.1:9093 --web.listen-address=10.99.99.1:9093" $ARGS || fail "full: listen addresses"
grep -q -- "--cluster.listen-address=10.99.99.1:9094" $ARGS || fail "full: cluster listener"
grep -q -- "--cluster.peer=10.99.99.2:9094 --cluster.peer=10.99.99.3:9094'" $ARGS || fail "full: peers"
grep -q -- "--cluster.peer=10.99.99.1:" $ARGS && fail "full: itself as a peer"
grep -q -- "--template.default" $ARGS && fail "full: Fedora's --template.default"
grep -q "^ExecStart=-/usr/sbin/hex_log_event -e SYS00002W node=cc1$" $CHECKER || fail "full: alert checker"
grep -q "^OnUnitActiveSec=30m$" $TIMER || fail "full: alert check interval"
echo "  ok  args, checker      -> clustered with the two others, check every 30m"

# ---- 6. nothing changed: nothing rewritten ----
touch -d '2020-01-01' $CONF $ARGS $PREFIX
FULL="$BASE
$SENDER
$TRIGGERS
alertmanager.check.enabled=true
alertmanager.check.eventid=SYS00002W
alertmanager.check.interval=30m
alertmanager.extra.prefix=Site"
run_case same "$FULL" "$FULL
alertmanager.resp.4.description=touched"
[ "$(stat -c %Y $CONF $ARGS $PREFIX | sort -u)" = "$(date -d '2020-01-01' +%s)" ] || fail "same: a file was rewritten"
echo "  ok  unchanged          -> no file rewritten"

# ---- 7. amtool, where installed ----
if command -v amtool >/dev/null 2>&1; then
    amtool check-config $CONF >/tmp/commit_alertmanager_amtool.log 2>&1 || fail "amtool: $(cat /tmp/commit_alertmanager_amtool.log)"
    echo "  ok  amtool             -> check-config SUCCESS"
else
    echo "  --  amtool             -> not installed, skipped"
fi

# ---- 4. the other TLS policies, auth off, no sender ----
run_case mandatory "" "$BASE
$(echo "$SENDER" | sed 's/tls=opportunistic/tls=mandatory/; s/auth=true/auth=false/')
$TRIGGERS"
grep -q "^    require_tls: true$" $CONF || fail "mandatory: require_tls is not true"
grep -q "opportunistic_tls" $CONF && fail "mandatory: opportunistic_tls rendered"
grep -q "^      insecure_skip_verify: false$" $CONF || fail "mandatory: the certificate is not verified"
grep -q "auth_username\|auth_password" $CONF && fail "auth false: credentials rendered"
echo "  ok  mandatory          -> STARTTLS required, certificate verified, no auth"

run_case none "" "$BASE
$(echo "$SENDER" | sed 's/tls=opportunistic/tls=none/')
$TRIGGERS"
grep -q "^    require_tls: false$" $CONF || fail "none: require_tls is not false"
grep -q "opportunistic_tls" $CONF && fail "none: opportunistic_tls rendered"
echo "  ok  none               -> never upgrades"

run_case nosender "" "$BASE
$(echo "$SENDER" | grep -v 'sender.email.host')
$TRIGGERS"
grep -q "email_configs" $CONF && fail "nosender: mail receivers without a sender"
grep -q "^- name: 'slack-0'$" $CONF || fail "nosender: the Slack receiver went too"
[ -f $CHECKER ] && fail "nosender: the alert checker is still there with the check off"
echo "  ok  no sender          -> no mail, Slack kept; check off removes the checker"

echo "config_alertmanager: all cases passed"
