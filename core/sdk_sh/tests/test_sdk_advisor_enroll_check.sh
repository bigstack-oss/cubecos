#!/bin/bash
#
# Unit test for the token check advisor_enroll runs before it changes the
# node (ENROL-R2c, cube-ai-advisor#769): a refused token installs no agent,
# writes no Advisor URL and trusts no CA, says why, and returns non-zero.
#
# Self-contained: stubs the download, the verification and the node's role;
# the "downloaded agent" is a script that answers enroll -check.
# Run:  bash test_sdk_advisor_enroll_check.sh   (exit 0 = pass)
#
# shellcheck disable=SC2034  # read by the eval-ed functions
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="$DIR/../modules/sdk_advisor.sh"

for f in _advisor_refusal_reason _advisor_fetch advisor_enroll ; do
    fn="$(awk -v want="^$f\\\\(\\\\)" '$0 ~ want {f=1} f{print} f&&/^}/{exit}' "$SRC")"
    [ -n "$fn" ] || { echo "FAIL: $f not found in $SRC"; exit 1; }
    eval "$fn"
done

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

ADVISOR_MANIFEST_NAME=manifest.txt
ADVISOR_SIGNATURE_NAME=manifest.txt.sig
ADVISOR_MLDSA_SIGNATURE_NAME=manifest.txt.mldsa.sig
ADVISOR_URL_FILE="$WORK/advisor-url"
echo secret > "$WORK/token"
echo ca > "$WORK/ca"

CALLS="$WORK/calls"
CHECK_RC=4
is_control_node() { return 0 ; }
advisor_cluster_id() { echo prod-01 ; }
advisor_agent_arch() { echo amd64 ; }
_advisor_proxy() { : ; }
advisor_verify_release() { echo "verify" >> "$CALLS" ; return 0 ; }
advisor_trust_ca() { echo "trust_ca $1" >> "$CALLS" ; }
_advisor_write_file() { echo "write $1" >> "$CALLS" ; }
advisor_install_release() { echo "install $3" >> "$CALLS" ; return 1 ; }
# Every file fetched (HTTP 200); the agent answers the check with $CHECK_RC.
_advisor_curl()
{
    local out=""
    echo "curl $*" >> "$CALLS"
    while [ $# -gt 0 ] ; do
        [ "$1" = -o ] && out=$2
        shift
    done
    case $out in
        *cube-advisor-agent_linux_amd64)
            cat > "$out" <<AGENT
#!/bin/bash
echo "agent \$*" >> "$CALLS"
echo "stdin \$(cat)" >> "$CALLS"
echo "SSL_CERT_FILE=\${SSL_CERT_FILE:-}" >> "$CALLS"
[ "\$CHECK_RC" = 4 ] && echo "The Advisor refused the enrolment token: it was withdrawn. Ask for a fresh one on the Advisor's Fleet -> Enrol cluster." >&2
exit \$CHECK_RC
AGENT
            ;;  # left 0644, as curl leaves it
        *) : > "$out" ;;
    esac
    printf 200
}
export CHECK_RC

fail() { echo "FAIL: $1"; exit 1; }

# ---- behaviour: ENROL-R2c -- a withdrawn token changes nothing ----
: > "$CALLS"
out=$(advisor_enroll https://advisor.example 0.4.30 "$WORK/ca" < "$WORK/token" 2>&1)
rc=$?
[ $rc -eq 4 ] || fail "refused token returned $rc, want 4: $out"
[[ "$out" == *"it was withdrawn"* ]] || fail "no reason given: $out"
[[ "$out" == *"Nothing was changed on this node."* ]] || fail "no 'nothing changed' line: $out"
grep -q "enroll -check" "$CALLS" || fail "the token was not checked: $(cat "$CALLS")"
grep -q "agent enroll -check .*-token-stdin" "$CALLS" || fail "the check did not read the token on stdin: $(cat "$CALLS")"
grep -qx "stdin secret" "$CALLS" || fail "the secret did not reach the check on stdin: $(cat "$CALLS")"
grep -q "^curl.*secret" "$CALLS" && fail "the secret was in curl's argv: $(cat "$CALLS")"
grep -q "token-file" "$CALLS" && fail "a token file was passed: $(cat "$CALLS")"
grep -q "SSL_CERT_FILE=$WORK/ca" "$CALLS" || fail "the check did not verify with the token's CA: $(cat "$CALLS")"
grep -Eq "^(install|write|trust_ca)" "$CALLS" && fail "a refused token changed the node: $(cat "$CALLS")"

# ---- an unreachable Advisor changes nothing either ----
: > "$CALLS"
CHECK_RC=5
out=$(advisor_enroll https://advisor.example 0.4.30 "$WORK/ca" < "$WORK/token" 2>&1)
rc=$?
[ $rc -eq 5 ] || fail "unreachable returned $rc, want 5: $out"
grep -Eq "^(install|write|trust_ca)" "$CALLS" && fail "an unreachable Advisor changed the node: $(cat "$CALLS")"

# ---- a usable token goes on: URL, CA, then the install ----
for CHECK_RC in 0 2 8 ; do
    : > "$CALLS"
    out=$(advisor_enroll https://advisor.example 0.4.30 "$WORK/ca" < "$WORK/token" 2>&1)
    [ $? -ne 0 ] || fail "check $CHECK_RC: the stubbed install failed but enrol succeeded"
    got=$(grep -E "^(agent|write|trust_ca|install)" "$CALLS" | cut -d' ' -f1-3 | tr '\n' '|')
    want="agent enroll -check|write $ADVISOR_URL_FILE|trust_ca $WORK/ca|install /usr/local/bin/cube-advisor-agent|"
    [ "$got" = "$want" ] || fail "check $CHECK_RC: order $got, want $want"
done

echo "PASS"
