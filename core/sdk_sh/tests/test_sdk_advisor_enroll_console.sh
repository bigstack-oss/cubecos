#!/bin/bash
#
# Unit test for the console-access line advisor_enroll_token prints in
# ../modules/sdk_advisor.sh.
#
# The Advisor decides console access at enrolment, not the token (ENROL-R7c):
# granted with a CA is trusted; a refusal the agent reports, or a token that
# asked for none, says "not granted by the Advisor"; granted without a CA
# warns without blaming an old Advisor.
#
# Self-contained: stubs the decode, the enrolment and the agent binary.
# Run:  bash test_sdk_advisor_enroll_console.sh   (exit 0 = pass)
#
# shellcheck disable=SC2034  # read by the eval-ed functions
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="$DIR/../modules/sdk_advisor.sh"

for f in advisor_enroll_token _advisor_enroll_token_in _advisor_token_sweep ; do
    fn="$(awk -v want="^$f\\\\(\\\\)" '$0 ~ want {f=1} f{print} f&&/^}/{exit}' "$SRC")"
    [ -n "$fn" ] || { echo "FAIL: $f not found in $SRC"; exit 1; }
    eval "$fn"
done

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

ADVISOR_IDENTITY_DIR="$WORK/id"
ADVISOR_TOKEN_DIR_PREFIX="$WORK/advisor-token"
ADVISOR_URL_FILE="$WORK/url"
ADVISOR_AGENT_BIN="$WORK/agent"
mkdir -p "$ADVISOR_IDENTITY_DIR"
echo token > "$WORK/token"

CONSOLE=true AGENT_OUT=""
DENIED="Console access: not granted by the Advisor for this cluster"
_advisor_token_decode() { cat >/dev/null ; echo https://advisor.example > "$1/url" ; echo "$CONSOLE" > "$1/console" ; echo s ; }
_advisor_write_file() { : ; }
# The agent's enrol output, as advisor_enroll passes it on.
advisor_enroll() { cat >/dev/null ; echo "Enrolled c1 as node n1" ; [ -n "$AGENT_OUT" ] && echo "$AGENT_OUT" ; return 0 ; }
advisor_console_trust() { echo "trusted $1" ; }

fail() { echo "FAIL: $1"; exit 1; }
enrol() { out=$(advisor_enroll_token v1 < "$WORK/token" 2>&1) || fail "enrol failed: $out" ; }
CA="$ADVISOR_IDENTITY_DIR/console-ca.pub"

# ---- granted, with a CA: trusted ----
CONSOLE=true AGENT_OUT="" ; echo ca > "$CA"
enrol
[[ "$out" == *"trusted $CA"* && "$out" == *"enabled for this cluster"* ]] || fail "granted with CA: $out"

# ---- not granted by the Advisor, though the token asked (QA run 11) ----
CONSOLE=true AGENT_OUT="$DENIED" ; rm -f "$CA"
enrol
[ "$(grep -cxF "$DENIED" <<<"$out")" -eq 1 ] || fail "want the refusal once: $out"
[[ "$out" != *predates* && "$out" != *enabled* && "$out" != *Warning* ]] || fail "misleading line: $out"

# ---- not granted, an agent that dropped old trust: our line is added ----
CONSOLE=true AGENT_OUT="Console access: not granted; removed the console trust left from before"
echo stale > "$CA"
enrol
[[ "$out" == *"$DENIED"* ]] || fail "no refusal line: $out"
[[ "$out" != *trusted* && "$out" != *enabled* ]] || fail "a refused console was trusted: $out"
rm -f "$CA"

# ---- granted without a CA: a warning, no old-Advisor blame ----
CONSOLE=true AGENT_OUT=""
enrol
[[ "$out" == *"Warning:"*"sent no console CA"* ]] || fail "no warning: $out"
[[ "$out" != *predates* && "$out" != *enabled* ]] || fail "misleading line: $out"

# ---- the token asked for none ----
CONSOLE=false AGENT_OUT=""
enrol
[[ "$out" == *"$DENIED"* ]] || fail "token-off path: $out"

echo "PASS"
