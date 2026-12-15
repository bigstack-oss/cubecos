#!/bin/bash
#
# Unit test for remote_run (../modules.pre/sdk_remote.sh) and host_remote_run
# (../modules.pre/sdk_license.sh): a glob in the command expands on the node the command
# is sent to, not on the node that sends it (#2528). Self-contained: a fake ssh runs the
# command it gets in a new shell, in the target's own directory, as its sshd does.
# Run: bash test_remote_run_globs.sh   (exit 0 = pass)
#
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

extract(){ awk -v f="^$2\\(\\)" '$0~f{p=1} p{print} p&&/^}/{exit}' "$1"; }
pass=0 fail=0
ck(){ [ "$1" = "$2" ] && pass=$((pass+1)) || { fail=$((fail+1)); echo "FAIL: $3 -> got '$1' want '$2'"; }; }

T=$(mktemp -d) ; trap 'rm -rf "$T"' EXIT
mkdir "$T/cc1" "$T/cc2" ; touch "$T/cc1/log.1" "$T/cc2/log.2"
VERBOSE=0 HOSTNAME=cc1
is_sshable(){ :; }
ssh(){ local h=${1#root@}; shift; ( cd "$T/$h" && bash -c "$*" ); }
cd "$T/cc1" || exit 1

for f in sdk_remote.sh:remote_run sdk_license.sh:host_remote_run ; do
    fn=${f#*:}
    eval "$(extract "$DIR/../modules.pre/${f%:*}" "$fn")"
    [ "$(type -t "$fn")" = function ] || { echo "FAIL: $fn not extracted"; exit 1; }
    ck "$($fn cc2 "echo log.*")" "log.2" "$fn: a glob expands on the target"
    ck "$($fn cc2 "ls log.1 >/dev/null 2>&1 || echo none")" "none" "$fn: one string is a whole command line"
    ck "$($fn cc2 echo one two)" "one two" "$fn: separate words are one command"
done
# on this node host_remote_run runs the words itself, a one-string command included
ck "$(host_remote_run cc1 "echo log.*")" "log.1" "host_remote_run: this node, no ssh"

echo "pass=$pass fail=$fail"
[ $fail -eq 0 ]
