#!/bin/bash
#
# Unit test: advisor_enroll_token removes its copy of the token on every path
# (success, refusal, error, a signal, a dropped ssh), even though
# advisor_enroll sets its own RETURN trap; each enrol first sweeps the folders
# of enrols that are no longer running, never a live one.
# Run:  bash test_sdk_advisor_enroll_token_cleanup.sh   (exit 0 = pass)
#
# shellcheck disable=SC2034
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
TMPS="$WORK/run"; mkdir "$TMPS"
ADVISOR_IDENTITY_DIR="$WORK/id"
echo cubeadv1.x > "$WORK/token"

# Token dirs land in $TMPS, not /run.
ADVISOR_TOKEN_DIR_PREFIX="$TMPS/advisor-token"
_advisor_token_decode() { cat >/dev/null ; echo https://a > "$1/url" ; echo false > "$1/console" ; echo secret ; }
advisor_current_release() { echo 0.4.30 ; }
# Like the real one: its own RETURN trap.
# HOLD: a file that, while it exists, keeps the enrol running.
HOLD="$WORK/hold"
advisor_enroll() {
    cat >/dev/null ; local tmp; tmp=$(command mktemp -d "$WORK/rel.XXXXXX"); trap 'rm -rf "${tmp:-}"' RETURN
    echo "Tunnel service started; hex_config starts it on every boot from here."
    while [ -e "$HOLD" ] ; do sleep 0.1 ; done
    return "$ENROLL_RC"
}

fail() { echo "FAIL: $1"; exit 1; }

# behaviour: ENROL-R2b -- nothing of the token stays on the node
for ENROLL_RC in 0 4 1 ; do
    advisor_enroll_token < "$WORK/token" >/dev/null 2>&1
    left=$(ls "$TMPS")
    [ -z "$left" ] || fail "enrol rc=$ENROLL_RC left the token behind: $left"
done

# owner_of_new: waits for the running enrol's folder; prints its owner PID.
owner_of_new() {
    local i d
    for i in $(seq 50) ; do
        for d in "$TMPS"/advisor-token.* ; do
            [ -s "$d/owner" ] && { cat "$d/owner" ; return 0 ; }
        done
        sleep 0.1
    done
    return 1
}

# A killed run (HUP, INT, TERM) leaves no folder.
ENROLL_RC=0
for sig in HUP INT TERM ; do
    : > "$HOLD"
    advisor_enroll_token < "$WORK/token" >/dev/null 2>&1 &
    bg=$!
    pid=$(owner_of_new) || fail "no owner recorded"
    kill -"$sig" "$pid"
    rm -f "$HOLD"
    wait "$bg"
    left=$(ls "$TMPS")
    [ -z "$left" ] || fail "a run killed by SIG$sig left the token behind: $left"
done

# The ssh it reports over drops mid-run (QA run 18): the next write is a
# SIGPIPE, and still no folder is left.
: > "$HOLD"
( advisor_enroll_token < "$WORK/token" 2>&1 ; echo "done" ) | { IFS= read -r _ ; exec 0<&- ; rm -f "$HOLD" ; sleep 1 ; }
left=$(ls "$TMPS")
[ -z "$left" ] || fail "a dropped ssh left the token behind: $left"

# The sweep: a dead owner's folder and an ownerless one over 60 min old go;
# a live owner's and a just-made ownerless one stay.
sleep 30 & live=$!
( exit 0 ) & dead=$! ; wait "$dead"
mkdir "$TMPS/advisor-token.dead" "$TMPS/advisor-token.live" "$TMPS/advisor-token.new" "$TMPS/advisor-token.old"
echo "$dead" > "$TMPS/advisor-token.dead/owner"
echo "$live" > "$TMPS/advisor-token.live/owner"
touch -d '2 hours ago' "$TMPS/advisor-token.old"
ENROLL_RC=0
advisor_enroll_token < "$WORK/token" >/dev/null 2>&1
[ -e "$TMPS/advisor-token.dead" ] && fail "a dead enrol's folder was not swept"
[ -e "$TMPS/advisor-token.old" ] && fail "an old ownerless folder was not swept"
[ -e "$TMPS/advisor-token.live" ] || fail "a live enrol's folder was swept"
[ -e "$TMPS/advisor-token.new" ] || fail "a just-made folder was swept"
kill "$live" 2>/dev/null ; wait "$live" 2>/dev/null
_advisor_token_sweep
[ -e "$TMPS/advisor-token.live" ] && fail "a folder whose owner ended was not swept"
rm -rf "$TMPS"/advisor-token.*

# Its caller's traps are untouched.
trap 'echo caller' USR1
before="$(trap -p USR1 EXIT HUP TERM PIPE)"
advisor_enroll_token < "$WORK/token" >/dev/null 2>&1
[ "$(trap -p USR1 EXIT HUP TERM PIPE)" = "$before" ] || fail "the caller's traps were replaced: $(trap -p)"
trap - USR1
echo "PASS"
