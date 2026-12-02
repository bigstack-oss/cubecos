#!/bin/bash
#
# Unit test for fixpack_precheck in ../../main/proj_functions refusing a fixpack that this
# node's history has installed (#2239). hex_fixpack_install sources the fixpack's fixpack.info
# and then calls fixpack_precheck, before any hook, backup or rollback point; a second install
# of the same fixpack used to get through and push a second rollback point.
#
# Self-contained: hex_config's history and hex_sdk are faked, git is a throwaway repository;
# no cluster. Run: bash test_...sh
#
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROG=test
body="$(awk '/^fixpack_precheck\(\)/{p=1} p{print} p&&/^}/{exit}' "$DIR/../../main/proj_functions")"
[ -n "$body" ] || { echo "FAIL: fixpack_precheck not extracted"; exit 1; }
eval "$body"
. "$DIR/../modules/sdk_fixpack.sh"

pass=0 fail=0
chk(){ if [ "$2" = "$3" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $1: got [$2] want [$3]"; fi; }
has(){ case "$2" in *"$3"*) pass=$((pass+1));; *) fail=$((fail+1)); echo "FAIL: $1: [$2] lacks [$3]";; esac; }

# this node's history as `hex_config fixpack_get_history` prints it; HIST_RC fakes an unreadable one
HIST='' HIST_RC=0
/usr/sbin/hex_config(){ [ "$1" = fixpack_get_history ] || return 1 ; [ -n "$HIST" ] && echo "$HIST" ; return $HIST_RC ; }
hex_sdk(){ case $1 in fixpack_installed) fixpack_installed ;; _git_identity) : ;; *) return 1 ;; esac ; }
# a node with a clean git record, so only the history check can refuse
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
CUBE_GIT_WORKTREE=$T/wt
git init -q "$CUBE_GIT_WORKTREE"
git -C "$CUBE_GIT_WORKTREE" config user.email t@t && git -C "$CUBE_GIT_WORKTREE" config user.name t
FIXPACK_ID=dummy-rollback-v3.2.0 FIXPACK_NAME=dummy-rollback-v3.2.0
H1='01 Dec 2026 00:00:00|dummy-rollback-v3.2.0|dummy-rollback-v3.2.0|Yes|Installed|d|1'
H2='02 Dec 2026 00:00:00|dummy-rollback-v3.2.0|dummy-rollback-v3.2.0|No|Uninstalled|d|2'
H3='03 Dec 2026 00:00:00|dummy-rollback-v3.2.0-hotfix|dummy-rollback-v3.2.0-hotfix|No|Installed|d|3'

# 1. never installed here (no history at all): passes
HIST=''
out=$(fixpack_precheck) ; rc=$?
chk "1 no history: passes" "$rc" 0
chk "1 no history: says nothing" "$out" ""

# 2. installed here: refused before anything else, with the reason
HIST="$H1"
out=$(fixpack_precheck) ; rc=$?
chk "2 installed: refused" "$rc" 1
chk "2 installed: reason" "$out" "- fixpack dummy-rollback-v3.2.0 (dummy-rollback-v3.2.0) is already installed on this node.
  To install it again, roll it back first."

# 3. installed, then rolled back: the latest action wins, so it may go on again
HIST="$H1
$H2"
out=$(fixpack_precheck) ; rc=$?
chk "3 rolled back: passes" "$rc" 0

# 4. another fixpack installed since does not hide this one's state
HIST="$H1
$H3"
out=$(fixpack_precheck) ; rc=$?
chk "4 installed, another after it: refused" "$rc" 1
HIST="$H3"
out=$(fixpack_precheck) ; rc=$?
chk "4 only one whose ID contains this one installed: passes" "$rc" 0

# 5. the history cannot be read: an install cannot be ruled out, so refuse
HIST='' HIST_RC=1
out=$(fixpack_precheck) ; rc=$?
chk "5 unreadable history: refused" "$rc" 1
has "5 unreadable history: reason" "$out" "fixpack history cannot be read"
HIST_RC=0

# 6. a node without a git repository skips the git checks; an installed fixpack is still refused
CUBE_GIT_WORKTREE=$T/no-repo ; mkdir -p "$CUBE_GIT_WORKTREE"
HIST="$H1"
out=$(fixpack_precheck) ; rc=$?
chk "6 no git repo, installed: refused" "$rc" 1
HIST=''
out=$(fixpack_precheck) ; rc=$?
chk "6 no git repo, not installed: passes" "$rc" 0

# 7. no FIXPACK_ID (test_git_push_identity.sh calls it so): the git checks only
FIXPACK_ID=''
HIST="$H1"
out=$(fixpack_precheck) ; rc=$?
chk "7 no FIXPACK_ID: not refused for history" "$rc" 0

echo "----"; echo "PASS=$pass FAIL=$fail"
[ "$fail" -eq 0 ] && { echo "OK: fixpack_precheck refuses an installed fixpack"; exit 0; } || exit 1
