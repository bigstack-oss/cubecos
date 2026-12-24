#!/bin/bash
#
# Unit test for ../upgrade-precheck.sh: a firmware update goes ahead only when every k3s server runs
# a minor the image can step from, one below its lowest ladder release up to its own release. Also
# checks core/main/update.sh runs it on k3s servers before anything else and fails the stage on it.
#
# Self-contained: the image's k3s binaries are scripts that print their version, and a k3s on PATH
# answers `kubectl get nodes` from $T/servers (or fails when $T/fail exists).
# Run: bash test_upgrade_precheck.sh
#
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CHECK="$DIR/../upgrade-precheck.sh"
UPDATE="$DIR/../../main/update.sh"
T=$(mktemp -d)
trap 'rm -rf $T' EXIT

pass=0 fail=0
ok() { pass=$((pass + 1)) ; }
bad() { fail=$((fail + 1)) ; echo "FAIL: $*" ; }

fakebin() { mkdir -p "$(dirname "$1")" ; printf '#!/bin/sh\necho "k3s version %s (0)"\n' "$2" > "$1" ; chmod +x "$1" ; }

mkdir -p $T/bin
cat > $T/bin/k3s <<EOF
#!/bin/sh
[ -e $T/fail ] && { echo "The connection to the server was refused" >&2 ; exit 1 ; }
cat $T/servers
EOF
chmod +x $T/bin/k3s
export PATH=$T/bin:$PATH

# image <final> [<ladder version>...]
image() {
    rm -rf $T/img ; fakebin $T/img/k3s "$1" ; shift
    for v in "$@" ; do fakebin $T/img/ladder/$v/k3s $v ; done
}
servers() { rm -f $T/fail ; printf '%s\n' "$@" > $T/servers ; }
run() { OUT=$(sh "$CHECK" $T/img 2>&1) ; RC=$? ; }

expect_ok() {
    run
    if [ $RC -eq 0 ] && [ -z "$OUT" ] ; then ok ; else bad "$1: rc=$RC out=$OUT" ; fi
}
expect_refused() {
    run
    if [ $RC -eq 1 ] && grep -qF -- "$2" <<< "$OUT" ; then ok ; else bad "$1: rc=$RC out=$OUT (want '$2')" ; fi
}

image v1.35.12+k3s1 v1.33.13+k3s2 v1.34.13+k3s1

servers "cube45 v1.32.13+k3s1" "cube46 v1.32.13+k3s1" "cube47 v1.32.13+k3s1"
expect_ok "every server on 3.2.0's k3s"

servers "cube45 v1.33.13+k3s2" "cube46 v1.34.13+k3s1" "cube47 v1.35.12+k3s1"
expect_ok "servers anywhere on the image's own releases"

servers "cube45 v1.32.13+k3s1" "cube46 v1.31.14+k3s1" "cube47 v1.32.13+k3s1"
expect_refused "one server a minor short" "Older: cube46 (v1.31.14+k3s1)"
expect_refused "names the range" "from v1.32 to v1.35.12+k3s1"
expect_refused "says how to finish" "hex_sdk k3s_upgrade_ladder"

servers "cube45 v1.27.16+k3s1" "cube46 v1.27.16+k3s1"
expect_refused "every server on the migration boot's step" "Older: cube45 (v1.27.16+k3s1) cube46 (v1.27.16+k3s1)"

servers "cube45 v1.36.7+k3s1"
expect_refused "a newer k3s than the image's" "Newer: cube45 (v1.36.7+k3s1)"

servers "cube45 v1.32.13+k3s1" "cube46 garbage"
expect_refused "a version that does not parse" "Older: cube46 (garbage)"

servers "cube45 v1.32.13+k3s1" ; touch $T/fail
expect_refused "k3s does not answer" "cannot list the k3s servers"

servers ""
expect_refused "no servers listed" "cannot list the k3s servers"

image v1.35.12+k3s1
servers "cube45 v1.34.13+k3s1"
expect_ok "no ladder: one minor below the image's own"
servers "cube45 v1.33.13+k3s2"
expect_refused "no ladder: two minors below" "Older: cube45"

rm -rf $T/img ; mkdir -p $T/img ; printf '#!/bin/sh\nexit 1\n' > $T/img/k3s ; chmod +x $T/img/k3s
servers "cube45 v1.35.12+k3s1"
expect_refused "the image's k3s does not run" "cannot read the version"

# update.sh: only on k3s servers, before the first command that changes the node, and the stage fails
call=$(grep -n 'upgrade-precheck.sh' "$UPDATE" | head -1 | cut -d: -f1)
first=$(grep -n -E '^(rm|mkdir|cubectl node list -j|cp) ' "$UPDATE" | head -1 | cut -d: -f1)
if [ -n "$call" ] && [ -n "$first" ] && [ "$call" -lt "$first" ] ; then ok ; else bad "update.sh runs the check at line ${call:-none}, before line ${first:-none}" ; fi
if sed -n "${call:-1},\$p" "$UPDATE" | head -6 | grep -q 'exit 1' ; then ok ; else bad "update.sh does not exit 1 on a refusal" ; fi
if sed -n "${call:-1}p" "$UPDATE" | grep -qF '/etc/rancher/k3s/k3s.yaml' ; then ok ; else bad "update.sh runs the check off k3s servers too" ; fi

echo "$pass passed, $fail failed"
[ $fail -eq 0 ]
