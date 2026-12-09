#!/bin/bash
#
# Unit test: advisor_enroll_peers (ENROL-R3a).
#   - a peer whose identity the Advisor refuses and that predates this node's
#     identity (a revoked enrolment) is enrolled again, with force;
#   - a refused peer newer than this node's identity awaits verification and
#     is left alone;
#   - every peer gets its own (single-use) node token;
#   - a peer that fails makes the run fail;
#   - force enrols every other control node.
#
# Self-contained: extracts the functions under test and stubs remote_run,
# curl and the certificate clock.
# Run:  bash test_sdk_advisor_enroll_revoked_peers.sh   (exit 0 = pass)
#
# shellcheck disable=SC2034  # read by the eval-ed functions
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="$DIR/../modules/sdk_advisor.sh"

for f in _advisor_proxy _advisor_curl _advisor_refusal_reason _advisor_fetch \
         _advisor_node_token advisor_enroll_peers ; do
    fn="$(awk -v want="^$f\\\\(\\\\)" '$0 ~ want {f=1} f{print} f&&/^}/{exit}' "$SRC")"
    [ -n "$fn" ] || { echo "FAIL: $f not found in $SRC"; exit 1; }
    eval "$fn"
done

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
export TMPDIR="$WORK"

pass=0 fail=0
ok()   { pass=$((pass+1)); }
bad()  { fail=$((fail+1)); echo "FAIL: $1"; }
check(){ if [ "$2" = "$3" ] ; then ok ; else bad "$1: got '$2', want '$3'" ; fi ; }
has()  { if [[ "$2" == *"$3"* ]] ; then ok ; else bad "$1: '$3' not in: $2" ; fi ; }

HEX_SDK=/usr/sbin/hex_sdk
HOSTNAME=cube45
CUBE_NODE_LIST_HOSTNAMES=(cube45 cube46 cube47)
ADVISOR_IDENTITY_DIR="$WORK/id"
ADVISOR_AGENT_CERT="$ADVISOR_IDENTITY_DIR/agent.crt"
ADVISOR_AGENT_KEY="$ADVISOR_IDENTITY_DIR/agent.key"
ADVISOR_CONSOLE_CA="$WORK/console-ca.pub"
ADVISOR_PROXY_FILE="$WORK/no-proxy"
mkdir -p "$ADVISOR_IDENTITY_DIR"
touch "$ADVISOR_AGENT_CERT" "$ADVISOR_AGENT_KEY" "$ADVISOR_IDENTITY_DIR/enrollment-ca.crt"
echo adv.example:8443 > "$ADVISOR_IDENTITY_DIR/server"

# This node re-enrolled at t=2000; the certificate clock is stubbed.
_advisor_cert_epoch() { echo 2000 ; }

# Per-peer answers to advisor_identity_check and advisor_enroll_token.
declare -A STATE=() ENROL_RC=()
LOG="$WORK/log"
remote_run() {
    local node=$1 ; shift
    case "$*" in
        *is_control_node) return 0 ;;
        *advisor_identity_check*) echo "${STATE[$node]:-unknown}" ;;
        *advisor_enroll_token*)
            # The token arrives on stdin, never in the command.
            echo "token $node $(cat)" >> "$LOG"
            [[ "$*" == *cubeadv1* || "$*" == */run/* ]] && echo "token in argv: $*" >> "$LOG"
            local f=no ; [[ "$*" == *"advisor_enroll_token force"* ]] && f=force
            echo "enrol $node $f" >> "$LOG"
            echo "fingerprint of $node"
            return "${ENROL_RC[$node]:-0}" ;;
        *) echo "unexpected remote_run $node $*" >> "$LOG" ; return 1 ;;
    esac
}

# node-tokens: a new token per call, or $TOKEN_CODE.
TOKEN_CODE=200
curl() {
    local out=''
    while [ $# -gt 0 ] ; do
        case $1 in -o) out=$2 ; shift ;; esac
        shift
    done
    # Runs in a subshell: the count lives in a file.
    echo $(( $(cat "$WORK/n" 2>/dev/null || echo 0) + 1 )) > "$WORK/n"
    if [ "$TOKEN_CODE" = 200 ] ; then
        printf '{"token":"cubeadv1.tok%s"}' "$(cat "$WORK/n")" > "$out"
    else
        printf 'Unauthorized\n' > "$out"
    fi
    printf '%s' "$TOKEN_CODE"
}

run() {  # run [force] -- sets out, rc
    rm -f "$LOG" ; touch "$LOG"
    out=$(advisor_enroll_peers "$@" 2>&1) ; rc=$?
}

# ---- QA's case: the cluster came back; cube45 re-enrolled, peers revoked ----
STATE=([cube46]="refused 1000" [cube47]="refused 1000") ENROL_RC=()
run
check "revoked rc" "$rc" 0
check "revoked enrolments" "$(grep ^enrol "$LOG")" $'enrol cube46 force\nenrol cube47 force'
check "one token per peer" "$(grep ^token "$LOG" | awk '{print $3}' | sort -u | wc -l)" 2
has "revoked said" "$out" "Identity revoked by the Advisor, replacing: cube46 cube47"
has "agent count line" "$out" "Enrolling 2 node(s): cube46 cube47"
check "token on stdin only" "$(grep -c "token in argv" "$LOG")" 0

# ---- fresh fan-out, second pass: peers await verification, left alone ----
STATE=([cube46]="refused 2100" [cube47]="refused 2100")
run
check "waiting rc" "$rc" 0
check "waiting no enrolment" "$(grep -c ^enrol "$LOG")" 0
has "waiting said" "$out" "Awaiting verification on the Advisor's enrolment page: cube46 cube47"
has "waiting all enrolled" "$out" "Every control node of this cluster is already enrolled."

# ---- all live: nothing to do ----
STATE=([cube46]=live [cube47]=live)
run
check "live rc" "$rc" 0
check "live no enrolment" "$(grep -c ^enrol "$LOG")" 0

# ---- one with no identity, one live ----
STATE=([cube46]=none [cube47]=live)
run
check "none enrolments" "$(grep ^enrol "$LOG")" "enrol cube46 no"

# ---- the Advisor cannot be asked about a peer: left, run fails ----
STATE=([cube46]=live [cube47]=unknown)
run
check "unknown rc" "$rc" 1
check "unknown no enrolment" "$(grep -c ^enrol "$LOG")" 0
has "unknown said" "$out" "could not ask the Advisor about: cube47"

# ---- force: every other control node, whatever the Advisor says ----
STATE=([cube46]=live [cube47]=live)
run force
check "force rc" "$rc" 0
check "force enrolments" "$(grep ^enrol "$LOG")" $'enrol cube46 force\nenrol cube47 force'
check "force one token per peer" "$(grep ^token "$LOG" | awk '{print $3}' | sort -u | wc -l)" 2

# ---- a peer that fails fails the run (the pipe through sed hid it) ----
ENROL_RC=([cube47]=4)
run force
check "peer failure rc" "$rc" 1
has "peer failure said" "$out" "enrolment did not complete on: cube47"

# ---- the Advisor refuses this node: its words, every peer listed ----
ENROL_RC=() TOKEN_CODE=401
run force
check "token refused rc" "$rc" 1
has "token refused reason" "$out" "the Advisor refused this node's identity (HTTP 401)"
has "token refused nodes" "$out" "enrolment did not complete on: cube46 cube47"
TOKEN_CODE=200

echo "pass=$pass fail=$fail"
[ $fail -eq 0 ]
