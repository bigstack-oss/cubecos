#!/bin/bash
#
# Unit test: a refused enrolment token says the Advisor's own reason, or a
# plain "refused the token (HTTP <code>)", never curl's text, and fails with
# the refusal's code (ENROL-R2c).
#
# Self-contained: extracts the functions under test and stubs curl.
# Run:  bash test_sdk_advisor_enroll_refusal.sh   (exit 0 = pass)
#
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="$DIR/../modules/sdk_advisor.sh"

for f in _advisor_refusal_reason _advisor_fetch advisor_current_release \
         _advisor_token_decode advisor_enroll_token ; do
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
has()  { if [[ "$2" == *"$3"* ]] ; then ok ; else bad "$1: '$3' not in: $2" ; fi ; }
hasnt(){ if [[ "$2" != *"$3"* ]] ; then ok ; else bad "$1: '$3' in: $2" ; fi ; }
check(){ if [ "$2" = "$3" ] ; then ok ; else bad "$1: got '$2', want '$3'" ; fi ; }

# curl: answers HTTP $CODE with $BODY, or fails to connect when CODE=000.
CODE=200 BODY=
curl() {
    local out= a
    while [ $# -gt 0 ] ; do
        case $1 in -o) out=$2 ; shift ;; esac
        shift
    done
    if [ "$CODE" = 000 ] ; then
        echo "curl: (7) Failed to connect" >&2
        printf '000'
        return 7
    fi
    printf '%s' "$BODY" > "${out:-/dev/null}"
    printf '%s' "$CODE"
    [ "${CODE:0:1}" = 2 ]
}

TF="$WORK/token" ; echo secret > "$TF"
cur() {  # cur <code> <body> -- sets out, err, rc
    CODE=$1 BODY=$2
    out=$(advisor_current_release https://adv.example "$TF" 2>"$WORK/err") ; rc=$?
    err=$(cat "$WORK/err")
}

# ---- today's Advisor: a bare "Unauthorized" ----
cur 401 $'Unauthorized\n'
check "401 bare rc" "$rc" 4
check "401 bare msg" "$err" "Error: the Advisor refused the token (HTTP 401)"

# ---- a plain-text reason ----
cur 401 $'This enrolment token has expired. Get a fresh token on Fleet \xe2\x86\x92 Enrol cluster.\n'
check "401 reason msg" "$err" $'Error: This enrolment token has expired. Get a fresh token on Fleet \xe2\x86\x92 Enrol cluster.'

# ---- a JSON reason, under any of the usual keys ----
for k in reason error message ; do
    cur 401 "{\"$k\":\"This enrolment token was already used. Get a fresh token on Fleet -> Enrol cluster.\"}"
    check "401 json $k" "$err" "Error: This enrolment token was already used. Get a fresh token on Fleet -> Enrol cluster."
done
cur 403 '{"code":17}'
check "403 json without reason" "$err" "Error: the Advisor refused the token (HTTP 403)"

# ---- HTML or long bodies are not shown ----
cur 401 '<html><body>401 Authorization Required</body></html>'
check "401 html" "$err" "Error: the Advisor refused the token (HTTP 401)"
cur 401 "$(printf 'x%.0s' $(seq 400))"
check "401 long" "$err" "Error: the Advisor refused the token (HTTP 401)"

# ---- not a refusal ----
cur 404 $'Not Found\n'
check "404 rc" "$rc" 1
check "404 msg" "$err" "Error: the Advisor answered HTTP 404"

# ---- unreachable: our words, not curl's ----
cur 000 ""
check "unreachable rc" "$rc" 5
check "unreachable msg" "$err" "Error: the Advisor at https://adv.example could not be reached"

# ---- success ----
cur 200 '{"version":"0.5.1","protocol":3}'
check "200 rc" "$rc" 0
check "200 version" "$out" "0.5.1"
cur 200 'not json'
check "200 garbage rc" "$rc" 1
check "200 garbage quiet" "$err" ""

# ---- through advisor_enroll_token: rc carried, no misleading line ----
ADVISOR_IDENTITY_DIR="$WORK/id" ADVISOR_URL_FILE="$WORK/id/url"
ADVISOR_LEVEL_FILE="$WORK/id/level" ADVISOR_CONSENT_FILE="$WORK/id/consent"
_advisor_write_file() { :; }
advisor_trust_ca() { :; }
advisor_enroll() { echo "advisor_enroll reached" ; return 0 ; }
TOKEN=$(python3 -c '
import base64, gzip, json
b = gzip.compress(json.dumps({"url": "https://adv.example", "s": "secret"}).encode())
print("cubeadv1." + base64.urlsafe_b64encode(b).decode().rstrip("="))')
echo "$TOKEN" > "$WORK/pasted"
enrol() {  # enrol <code> <body>
    CODE=$1 BODY=$2
    out=$(advisor_enroll_token "$WORK/pasted" 2>&1) ; rc=$?
}
enrol 401 $'Unauthorized\n'
check "enrol 401 rc" "$rc" 4
has "enrol 401" "$out" "refused the token (HTTP 401)"
hasnt "enrol 401" "$out" "did not name an agent release"
hasnt "enrol 401" "$out" "curl:"
hasnt "enrol 401" "$out" "advisor_enroll reached"
enrol 000 ""
check "enrol unreachable rc" "$rc" 5
hasnt "enrol unreachable" "$out" "curl:"
enrol 200 '{}'
check "enrol no release rc" "$rc" 1
has "enrol no release" "$out" "did not name an agent release"
enrol 200 '{"version":"0.5.1"}'
check "enrol ok rc" "$rc" 0
has "enrol ok" "$out" "advisor_enroll reached"

echo "pass=$pass fail=$fail"
[ $fail -eq 0 ]
