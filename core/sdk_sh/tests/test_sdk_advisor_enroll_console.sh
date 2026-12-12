#!/bin/bash
#
# Unit test for the console-access line advisor_enroll_token prints in
# ../modules/sdk_advisor.sh.
#
# A token that chose console access, enrolled against an Advisor that holds
# none for this cluster, says so plainly; only an agent that cannot read the
# Advisor's consoleAccess flag gets the "predates agent 0.4.14" line.
#
# Self-contained: stubs the decode, the enrolment and the agent binary.
# Run:  bash test_sdk_advisor_enroll_console.sh   (exit 0 = pass)
#
# shellcheck disable=SC2034  # read by the eval-ed functions
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="$DIR/../modules/sdk_advisor.sh"

for f in _advisor_agent_states_console_access advisor_enroll_token _advisor_enroll_token_in ; do
    fn="$(awk -v want="^$f\\\\(\\\\)" '$0 ~ want {f=1} f{print} f&&/^}/{exit}' "$SRC")"
    [ -n "$fn" ] || { echo "FAIL: $f not found in $SRC"; exit 1; }
    eval "$fn"
done

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

ADVISOR_IDENTITY_DIR="$WORK/id"
ADVISOR_URL_FILE="$WORK/url"
ADVISOR_AGENT_BIN="$WORK/agent"
mkdir -p "$ADVISOR_IDENTITY_DIR"
echo token > "$WORK/token"

CONSOLE=true
_advisor_token_decode() { echo https://advisor.example > "$2/url" ; echo s > "$2/secret" ; echo "$CONSOLE" > "$2/console" ; }
_advisor_write_file() { : ; }
advisor_enroll() { return 0 ; }
advisor_console_trust() { echo "trusted $1" ; }

new_agent() { printf '#!/bin/bash\necho "  -console-ca string" >&2\nexit 2\n' > "$ADVISOR_AGENT_BIN" ; chmod +x "$ADVISOR_AGENT_BIN" ; }
old_agent() { printf '#!/bin/bash\necho "  -token-file string" >&2\nexit 2\n' > "$ADVISOR_AGENT_BIN" ; chmod +x "$ADVISOR_AGENT_BIN" ; }

fail() { echo "FAIL: $1"; exit 1; }

# ---- granted by the token, none held by the Advisor ----
new_agent
rm -f "$ADVISOR_IDENTITY_DIR/console-ca.pub"
out=$(advisor_enroll_token "$WORK/token" v1 2>&1) || fail "enrol failed: $out"
[[ "$out" == *"Console access is not granted for this cluster."* ]] || fail "no plain line: $out"
[[ "$out" != *predates* && "$out" != *enabled* ]] || fail "misleading line: $out"

# ---- an agent that cannot read the flag keeps the old line ----
old_agent
out=$(advisor_enroll_token "$WORK/token" v1 2>&1) || fail "enrol failed: $out"
[[ "$out" == *"predates agent 0.4.14"* ]] || fail "old line missing: $out"

# ---- granted and held ----
new_agent
echo ca > "$ADVISOR_IDENTITY_DIR/console-ca.pub"
out=$(advisor_enroll_token "$WORK/token" v1 2>&1) || fail "enrol failed: $out"
[[ "$out" == *"trusted"* && "$out" == *"enabled for this cluster"* ]] || fail "granted path: $out"

# ---- the token chose none ----
CONSOLE=false
out=$(advisor_enroll_token "$WORK/token" v1 2>&1) || fail "enrol failed: $out"
[[ "$out" == *"console access: not granted"* ]] || fail "token-off path: $out"

echo "PASS"
