#!/bin/bash
#
# migrate_alertmanager_tunings (#767): Kapacitor's four public alert tunings are renamed to
# config_alertmanager's names in the tuning policy and in settings.txt, values and enabled flags
# kept, and nothing else is touched. A policy without a tunings list, as a cluster that never set
# one has, migrates as a no-op. A policy yq cannot rewrite leaves everything for the next commit.
#
#   Run: bash test_migrate_alertmanager_tunings.sh       (needs yq, mikefarah v4)
#   SRC=<other sdk_migrate.sh> bash test_migrate_alertmanager_tunings.sh   runs it against another copy
#

SRC=${SRC:-$(dirname "${BASH_SOURCE[0]}")/../modules/sdk_migrate.sh}
if ! command -v yq >/dev/null 2>&1 ; then
    echo "SKIP: yq is not installed"
    exit 0
fi

T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
pass=0 fail=0
chk(){ # description actual expected
    if [ "$2" = "$3" ] ; then
        pass=$((pass+1)); printf 'PASS %-50s -> %s\n' "$1" "$2"
    else
        fail=$((fail+1)); printf 'FAIL %-50s -> got "%s", want "%s"\n' "$1" "$2" "$3"
    fi
}

sed -n '/^migrate_alertmanager_tunings()/,/^}/p' "$SRC" > "$T/fn.sh"
if [ -s "$T/fn.sh" ] ; then
    source "$T/fn.sh"
else
    chk "migrate_alertmanager_tunings exists" missing present
    migrate_alertmanager_tunings(){ return 127; }
fi

# shellcheck disable=SC2034  # read by the sourced function
STATE_DIR=$T/state
# shellcheck disable=SC2034  # read by the sourced function
POLICY_DIR=$T/policies
# shellcheck disable=SC2034  # read by the sourced function
SETTINGS_TXT=$T/settings.txt
log_warning(){ echo "$*" >> "$T/warn.log"; }
mkdir -p "$STATE_DIR" "$POLICY_DIR/tuning"
shipped="$(dirname "${BASH_SOURCE[0]}")/../../policies/tuning/tuning1_0.yml"
policy=$POLICY_DIR/tuning/tuning1_0.yml
names(){ yq -o=json "$policy" | jq -c '[.tunings[] | [.name, .value, .enabled]]'; }

# a cluster that never set a tuning: no tunings list at all
cp "$shipped" "$policy"
printf 'net.hostname = cc1\n' > "$SETTINGS_TXT"
: > "$T/warn.log"
migrate_alertmanager_tunings
chk "absent tunings list succeeds" "$?" 0
chk "absent tunings list leaves the policy as it was" "$(cmp -s "$shipped" "$policy" && echo same)" same
chk "absent tunings list marks the migration done" "$([ -f "$STATE_DIR/alertmanager_tunings_migrated" ] && echo done)" done
chk "absent tunings list warns nothing" "$(cat "$T/warn.log")" ""

# an upgraded cluster with the four set, a lookalike, an unpublished one and an unrelated one
rm -f "$STATE_DIR/alertmanager_tunings_migrated"
yq -i '.tunings += [
    {"enabled": true, "name": "unrelated.key", "value": "keep"},
    {"enabled": true, "name": "kapacitor.alert.check.enabled", "value": "false"},
    {"enabled": false, "name": "kapacitor.alert.check.eventid", "value": "SRV00008I"},
    {"enabled": true, "name": "kapacitor.alert.check.interval", "value": "30"},
    {"enabled": true, "name": "kapacitor.alert.extra.prefix", "value": "Site A"},
    {"enabled": true, "name": "kapacitor.alert.check.enabledx", "value": "x"},
    {"enabled": true, "name": "kapacitor.alert.default.foo", "value": "y"}
]' "$policy"
cat > "$SETTINGS_TXT" <<'EOF'
net.hostname = cc1
kapacitor.alert.check.enabled = false
kapacitor.alert.check.interval=30
kapacitor.alert.extra.prefix = Site A = B
kapacitor.alert.check.enabledx = x
kapacitor.alert.default.foo = y
api.kapacitor.alert.check.enabled = z
EOF
: > "$T/warn.log"
migrate_alertmanager_tunings
chk "set tunings succeed" "$?" 0
chk "policy: four renamed, values and flags kept, order kept" "$(names)" \
    '[["unrelated.key","keep",true],["alertmanager.check.enabled","false",true],["alertmanager.check.eventid","SRV00008I",false],["alertmanager.check.interval","30",true],["alertmanager.extra.prefix","Site A",true],["kapacitor.alert.check.enabledx","x",true],["kapacitor.alert.default.foo","y",true]]'
chk "policy: the rest kept" "$(yq 'del(.tunings)' "$policy")" "$(yq 'del(.tunings)' "$shipped")"
chk "settings: four renamed, the rest as it was" "$(cat "$SETTINGS_TXT")" "$(cat <<'EOF'
net.hostname = cc1
alertmanager.check.enabled = false
alertmanager.check.interval=30
alertmanager.extra.prefix = Site A = B
kapacitor.alert.check.enabledx = x
kapacitor.alert.default.foo = y
api.kapacitor.alert.check.enabled = z
EOF
)"
chk "set tunings mark the migration done" "$([ -f "$STATE_DIR/alertmanager_tunings_migrated" ] && echo done)" done
chk "set tunings warn nothing" "$(cat "$T/warn.log")" ""

# done once: a later commit does not touch what an operator writes under the old name
echo 'kapacitor.alert.check.interval = 60' >> "$SETTINGS_TXT"
cp "$policy" "$T/migrated.yml"
migrate_alertmanager_tunings
chk "second commit returns 0" "$?" 0
chk "second commit leaves settings alone" "$(tail -1 "$SETTINGS_TXT")" 'kapacitor.alert.check.interval = 60'

# rerun without the mark (a lost state dir): the migrated files stay as they are
sed -i '$d' "$SETTINGS_TXT"
cp "$SETTINGS_TXT" "$T/settings.migrated"
rm -f "$STATE_DIR/alertmanager_tunings_migrated"
migrate_alertmanager_tunings
chk "rerun leaves the migrated policy as it was" "$(cmp -s "$T/migrated.yml" "$policy" && echo same)" same
chk "rerun leaves the migrated settings as they were" "$(cmp -s "$T/settings.migrated" "$SETTINGS_TXT" && echo same)" same

# a policy yq cannot read: nothing renamed, not marked done, a warning, retried next commit
rm -f "$STATE_DIR/alertmanager_tunings_migrated"
printf 'kapacitor.alert.check.enabled = false\n' > "$SETTINGS_TXT"
printf 'tunings: [\n  - name: kapacitor.alert.check.enabled\n' > "$POLICY_DIR/tuning/broken.yml"
: > "$T/warn.log"
migrate_alertmanager_tunings 2>/dev/null
chk "unreadable policy returns 0" "$?" 0
chk "unreadable policy is not marked done" "$([ -f "$STATE_DIR/alertmanager_tunings_migrated" ] && echo done)" ""
chk "unreadable policy leaves settings for the retry" "$(cat "$SETTINGS_TXT")" 'kapacitor.alert.check.enabled = false'
chk "unreadable policy warns" "$(grep -c 'cannot rewrite .*broken.yml; retried on the next commit' "$T/warn.log")" 1
rm -f "$POLICY_DIR/tuning/broken.yml"
migrate_alertmanager_tunings
chk "the retry migrates" "$(cat "$SETTINGS_TXT")" 'alertmanager.check.enabled = false'

echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
