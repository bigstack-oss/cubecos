#!/bin/bash
#
# Test for the bootstrap log in ../../main/bootstrap_cube_config (#1407): every line of
# /run/cube_bootstrap.log carries a timestamp and the console text does not change; the
# same lines go to /var/log as they happen, so an unfinished boot leaves its record, for
# a bounded number of boots and lines; the log's readers still find what they look for.
#
# Runs the logging functions with their paths in a temp dir. BASH_BIN picks the shell
# (the script runs as /bin/sh, i.e. bash in posix mode).
# Run: bash test_...sh
#
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="${BOOTSTRAP_SRC:-$DIR/../../main/bootstrap_cube_config}"
BASH_BIN=${BASH_BIN:-bash}
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
pass=0 fail=0
chk(){ if [ "$2" = "$3" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $1: got [$2] want [$3]"; fi; }
R="$T/run.log" H="$T/kept.log"

# the settings and functions; console writes are captured in a file
{
    grep -E '^(export BOOTSTRAP_CUBE_(LOG|HISTORY)|BOOTSTRAP_HISTORY_)' "$SRC" | sed -e "s|/run/cube_bootstrap.log|$R|" -e "s|/var/log/cube_bootstrap.log|$H|"
    echo "space_filler=$(printf '%79s' '' | tr ' ' .)"
    awk '/^bootstrap_[a-z_]+\(\)/{p=1} p{print} p&&/^}/{p=0}' "$SRC"
    echo "bootstrap_console_write(){ printf '%s' \"\$1\" >> $T/console ; }"
} > "$T/lib"
run(){ { cat "$T/lib"; printf '%s\n' "$1"; } > "$T/script" ; $BASH_BIN --posix "$T/script" 2>"$T/err" ; }
newboot(){ rm -f "$R" "$T/console" ; }
TS='^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}[+-][0-9]{4} '
stripped(){ sed -E "s/$TS//" "$1" ; }

newboot
run 'bootstrap_log_rotate
bootstrap_status "Starting cluster"
bootstrap_run_logged printf "(parallel) processing: ceph\n\n  back\\\\slash %%d\n"
bootstrap_status "Bootstrap error: one
two"'
chk "every line has a timestamp" "$(grep -vcE "$TS" "$R")" "0"
chk "the text after it is the old line" "$(stripped "$R" | tr '\n' '|')" 'Starting cluster|(parallel) processing: ceph||  back\slash %d|Bootstrap error: one|two|'
filler=$(printf '%79s' '' | tr ' ' .)
printf '%s\rStarting cluster\r(parallel) processing: ceph\n\n  back\\slash %%d\n%s\rBootstrap error: one\ntwo\r' "$filler" "$filler" > "$T/want"
chk "console output is unchanged" "$(md5sum < "$T/console")" "$(md5sum < "$T/want")"
chk "the kept copy has the same lines" "$(cat "$H" 2>/dev/null)" "$(cat "$R")"
chk "nothing on stderr" "$(cat "$T/err")" ""

newboot
run 'bootstrap_run_logged sh -c "echo a ; sleep 2 ; echo b"'
t(){ date -d "$(grep " $1\$" "$R" | cut -d' ' -f1)" +%s ; }
d=$(( $(t b) - $(t a) ))
chk "a line is stamped when it is written" "$([ $d -ge 2 ] && [ $d -le 4 ] && echo y)" "y"

# boots that never finish still leave their record; only the last ones are kept
rm -f "$H"*
for n in 1 2 3 4 5 6 7 8 ; do newboot ; run "bootstrap_log_rotate ; bootstrap_status 'boot $n' ; kill -9 \$\$" ; done 2>/dev/null
chk "the current boot is in the main file" "$(stripped "$H")" "boot 8"
chk "the boot before is in .1" "$(stripped "$H.1")" "boot 7"
chk "five earlier boots are kept, no more" "$(ls "$T" | grep -c '^kept\.log\.')$(stripped "$H.5")" "5boot 3"
run 'bootstrap_log_rotate ; bootstrap_status "re-run"'
chk "a re-run in the same boot appends" "$(stripped "$H" | tr '\n' '|')" "boot 8|re-run|"

newboot ; rm -f "$H"*
run 'BOOTSTRAP_HISTORY_LINES=20 ; bootstrap_run_logged seq 100 ; for i in $(seq 50) ; do bootstrap_status "s$i" ; done'
chk "the kept copy is bounded" "$(wc -l < "$H")" "40"
chk "the live log is not" "$(wc -l < "$R")" "150"

newboot ; rm -f "$H"* ; mkdir "$H"
run 'bootstrap_status one ; bootstrap_status two ; echo alive > '"$T/alive"
chk "an unwritable kept copy does not stop the boot" "$(stripped "$R" | tr '\n' '|')$(cat "$T/alive")" "one|two|alive"
chk "  or print errors" "$(cat "$T/err")" ""
rmdir "$H"

# readers: is_rolling (sdk_is.sh), stats_bootstrap (sdk_stats.sh), whose return code
# cube-cos-api reads as "a line without fail/error exists"
newboot
run 'bootstrap_status "Rebooting node c2 (rolling upgrade)"'
chk "is_rolling's grep still matches" "$(grep -q -e 'Rebooting' -e 'rolling upgrade' "$R" && echo y)" "y"
chk "stats_bootstrap: a normal line returns 0" "$(egrep -v -q -i 'fail|error' "$R" 2>/dev/null; echo $?)" "0"
newboot
run 'bootstrap_status "Bootstrap error: x"'
chk "stats_bootstrap: only error lines return 1" "$(egrep -v -q -i 'fail|error' "$R" 2>/dev/null; echo $?)" "1"

echo "pass=$pass fail=$fail"; [ $fail -eq 0 ]
