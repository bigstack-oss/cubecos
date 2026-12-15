#!/bin/bash
#
# TEST - a failed `advisor enroll` exits non-zero through hex_cli -c, which
#        drops a command's return value and exits 0.
#
# Compiles the real cli_advisor.cpp against the stub headers (as
# test_config_advisor_targets.sh does); the driver's "enroll" mimics hex_cli -c
# and always returns 0, so a non-zero status can only come from the command.
#

fail() { echo "FAIL: $1"; exit 1; }

command -v g++ >/dev/null 2>&1 || { echo "SKIP: g++ not available"; exit 0; }

DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" >/dev/null && pwd )"
SRC="$DIR/../../cli_advisor.cpp"

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

FAKE_SDK="$WORK/fake_hex_sdk"
export CALL_LOG="$WORK/calls.log" SDK_RC=0

# Answers the enrol helpers with $SDK_RC, saying why on stderr as the sdk does.
cat > "$FAKE_SDK" <<'SDK'
#!/bin/bash
echo "$*" >> "$CALL_LOG"
[ "$SDK_RC" -ne 0 ] && echo "Error: the Advisor refused the token (HTTP 401)" >&2
exit "$SDK_RC"
SDK
chmod +x "$FAKE_SDK"

ROOT="$WORK/root"
g++ -Wall -Werror -Wno-unused-parameter -I"$DIR/stub" \
    -DHEX_SDK="\"$FAKE_SDK\"" -DADVISOR_TEST_TREE="\"$ROOT\"" \
    -o "$WORK/advisorctl" "$SRC" "$DIR/stub/cli_driver.cpp" \
    || fail "cli_advisor.cpp did not compile against the stub CLI headers"
V="$WORK/advisorctl"
CERT="$ROOT/etc/cube/advisor-agent/agent.crt"
mkdir -p "$(dirname "$CERT")"
TOKEN="cubeadv1.H4sIAAAAAAAA"

run() {  # run <stdin> [args] -- sets out, rc
    rc=0
    out=$(printf '%s' "$1" | "$V" enroll "${@:2}" 2>&1) || rc=$?
}

# ---- token refused: non-zero, the sdk's reason shown, no raw curl ----
SDK_RC=4 run "$TOKEN"$'\n'
[ "$rc" -ne 0 ] || fail "a refused token exited 0"
[[ "$out" == *"refused the token (HTTP 401)"* ]] || fail "the reason was not shown: $out"
[[ "$out" == *"Enrolment did not complete"* ]] || fail "no summary line: $out"
[[ "$out" == *"curl:"* ]] && fail "raw curl output leaked: $out"

# ---- token accepted: exit 0 ----
SDK_RC=0 run "$TOKEN"$'\n'
[ "$rc" -eq 0 ] || fail "a successful enrolment exited $rc"

# ---- not a token: non-zero, the sdk never called ----
rm -f "$CALL_LOG"
SDK_RC=0 run $'hello\n'
[ "$rc" -ne 0 ] || fail "a non-token exited 0"
[ -e "$CALL_LOG" ] && fail "a non-token reached the sdk"

# ---- no token, not enrolled: non-zero ----
rm -f "$CERT"
SDK_RC=0 run ""
[ "$rc" -ne 0 ] || fail "no token on an unenrolled node exited 0"

# ---- no token, enrolled: peers; their failure is non-zero ----
touch "$CERT"
rm -f "$CALL_LOG"
SDK_RC=1 run "" force
[ "$rc" -ne 0 ] || fail "a failed peer enrolment exited 0"
grep -qx "advisor_enroll_peers force" "$CALL_LOG" || fail "force did not reach advisor_enroll_peers: $(cat "$CALL_LOG")"
SDK_RC=0 run ""
[ "$rc" -eq 0 ] || fail "a successful peer enrolment exited $rc"

echo "PASS: test_config_advisor_enroll_exit"
