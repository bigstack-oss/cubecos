#!/bin/bash
#
# Unit test: advisor_enroll_token removes its copy of the token on every path
# (success, refusal, error), even though advisor_enroll sets its own RETURN trap.
# Run:  bash test_sdk_advisor_enroll_token_cleanup.sh   (exit 0 = pass)
#
# shellcheck disable=SC2034
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="$DIR/../modules/sdk_advisor.sh"

for f in advisor_enroll_token _advisor_enroll_token_in ; do
    fn="$(awk -v want="^$f\\\\(\\\\)" '$0 ~ want {f=1} f{print} f&&/^}/{exit}' "$SRC")"
    [ -n "$fn" ] || { echo "FAIL: $f not found in $SRC"; exit 1; }
    eval "$fn"
done

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
TMPS="$WORK/run"; mkdir "$TMPS"
ADVISOR_IDENTITY_DIR="$WORK/id"
echo cubeadv1.x > "$WORK/token"

# Token dirs land in $TMPS, not /run.
mktemp() { command mktemp -d "$TMPS/advisor-token.XXXXXX" ; }
_advisor_token_decode() { cat >/dev/null ; echo https://a > "$1/url" ; echo false > "$1/console" ; echo secret ; }
advisor_current_release() { echo 0.4.30 ; }
# Like the real one: its own RETURN trap.
advisor_enroll() { cat >/dev/null ; local tmp; tmp=$(command mktemp -d "$WORK/rel.XXXXXX"); trap 'rm -rf "${tmp:-}"' RETURN; return $ENROLL_RC ; }

fail() { echo "FAIL: $1"; exit 1; }

# behaviour: ENROL-R2b -- nothing of the token stays on the node
for ENROLL_RC in 0 4 1 ; do
    advisor_enroll_token < "$WORK/token" >/dev/null 2>&1
    left=$(ls "$TMPS")
    [ -z "$left" ] || fail "enrol rc=$ENROLL_RC left the token behind: $left"
done
echo "PASS"
