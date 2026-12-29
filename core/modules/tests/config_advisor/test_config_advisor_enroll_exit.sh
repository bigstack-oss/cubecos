#!/bin/bash
#
# TEST - `advisor enroll`: a failure exits non-zero through hex_cli -c, which
#        drops a command's return value and exits 0; the token is read by the
#        sdk on the CLI's stdin and reaches advisor_enroll_token on stdin, never
#        in argv or a file.
#
# Compiles the real cli_advisor.cpp against the stub headers (as
# test_config_advisor_targets.sh does); the driver's "enroll" mimics hex_cli -c
# and always returns 0, so a non-zero status can only come from the command.
# The fake hex_sdk runs the real advisor_enroll_prompt with the enrol steps
# stubbed.
#

fail() { echo "FAIL: $1"; exit 1; }

command -v g++ >/dev/null 2>&1 || { echo "SKIP: g++ not available"; exit 0; }

DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" >/dev/null && pwd )"
SRC="$DIR/../../cli_advisor.cpp"
SDK_SRC="$DIR/../../../sdk_sh/modules/sdk_advisor.sh"

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

ROOT="$WORK/root"
CERT="$ROOT/etc/cube/advisor-agent/agent.crt"
mkdir -p "$(dirname "$CERT")"
FAKE_SDK="$WORK/fake_hex_sdk"
export CALL_LOG="$WORK/calls.log" SDK_RC=0 SDK_SRC CERT

# argv is logged; the enrol steps log what reaches them on stdin and answer
# $SDK_RC, saying why on stderr as the sdk does.
cat > "$FAKE_SDK" <<'SDK'
#!/bin/bash
echo "argv $*" >> "$CALL_LOG"
ADVISOR_AGENT_CERT=$CERT
eval "$(awk '/^advisor_enroll_prompt\(\)/{f=1} f{print} f&&/^}/{exit}' "$SDK_SRC")"
advisor_enroll_token() {
    echo "enroll_token args=[$*] stdin=$(cat)" >> "$CALL_LOG"
    [ "$SDK_RC" -ne 0 ] && echo "Error: the Advisor refused the token (HTTP 401)" >&2
    return "$SDK_RC"
}
advisor_enroll_peers() {
    echo "enroll_peers args=[$*]" >> "$CALL_LOG"
    return "$SDK_RC"
}
cmd=$1 ; shift
"$cmd" "$@"
SDK
chmod +x "$FAKE_SDK"

g++ -Wall -Werror -Wno-unused-parameter -I"$DIR/stub" \
    -DHEX_SDK="\"$FAKE_SDK\"" -DADVISOR_TEST_TREE="\"$ROOT\"" \
    -o "$WORK/advisorctl" "$SRC" "$DIR/stub/cli_driver.cpp" \
    || fail "cli_advisor.cpp did not compile against the stub CLI headers"
V="$WORK/advisorctl"
TOKEN="cubeadv1.H4sIAAAAAAAA"

run() {  # run <stdin> [args] -- sets out, rc
    rm -f "$CALL_LOG"
    rc=0
    out=$(printf '%s' "$1" | "$V" enroll "${@:2}" 2>&1) || rc=$?
}

# ---- token refused: non-zero, the sdk's reason shown, no raw curl ----
SDK_RC=4 run "$TOKEN"$'\n'
[ "$rc" -ne 0 ] || fail "a refused token exited 0"
[[ "$out" == *"refused the token (HTTP 401)"* ]] || fail "the reason was not shown: $out"
[[ "$out" == *"Enrolment did not complete"* ]] || fail "no summary line: $out"
[[ "$out" == *"curl:"* ]] && fail "raw curl output leaked: $out"

# ---- token accepted: exit 0; on stdin only, never in argv or the output ----
SDK_RC=0 run "$TOKEN"$'\n'
[ "$rc" -eq 0 ] || fail "a successful enrolment exited $rc"
grep -qx "enroll_token args=\[\] stdin=$TOKEN" "$CALL_LOG" || fail "the token did not reach advisor_enroll_token on stdin: $(cat "$CALL_LOG")"
grep "^argv" "$CALL_LOG" | grep -q cubeadv1 && fail "the token was in argv: $(cat "$CALL_LOG")"
[[ "$out" == *cubeadv1* ]] && fail "the token was echoed: $out"
SDK_RC=0 run "$TOKEN"$'\n' force
grep -qx "enroll_token args=\[force\] stdin=$TOKEN" "$CALL_LOG" || fail "force did not reach advisor_enroll_token: $(cat "$CALL_LOG")"

# ---- not a token: non-zero, nothing enrolled ----
SDK_RC=0 run $'hello\n'
[ "$rc" -ne 0 ] || fail "a non-token exited 0"
grep -q "^enroll_" "$CALL_LOG" && fail "a non-token was enrolled: $(cat "$CALL_LOG")"

# ---- no token, not enrolled: non-zero ----
rm -f "$CERT"
SDK_RC=0 run ""
[ "$rc" -ne 0 ] || fail "no token on an unenrolled node exited 0"

# ---- no token, enrolled: peers; their failure is non-zero ----
touch "$CERT"
SDK_RC=1 run "" force
[ "$rc" -ne 0 ] || fail "a failed peer enrolment exited 0"
grep -qx "enroll_peers args=\[force\]" "$CALL_LOG" || fail "force did not reach advisor_enroll_peers: $(cat "$CALL_LOG")"
SDK_RC=0 run ""
[ "$rc" -eq 0 ] || fail "a successful peer enrolment exited $rc"

echo "PASS: test_config_advisor_enroll_exit"
