#
# TEST - the secret seed prompt of first-time setup and of `management cube set`
# (#1500). Compiles the real cli_cubesys.h and cli_cubeha.h against stub hex/*.h
# headers and feeds them answers.
#

command -v g++ >/dev/null 2>&1 || { echo "SKIP: g++ not available" ; exit 0 ; }

DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" >/dev/null && pwd )"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
STATE=$WORK/state
UUID='[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}'

fail() { echo "FAIL: $1" ; cat "$WORK/out" 2>/dev/null ; exit 1 ; }

g++ -std=c++17 -Wall -Werror -I"$DIR/stub" -I"$DIR/../.." -DCUBE_STATE_DIR="\"$STATE\"" \
    -o "$WORK/prompt" "$DIR/stub/driver.cpp" || fail "the prompts did not compile"

reset() { rm -rf "$STATE" ; mkdir -p "$STATE" ; }

# $1 = the policy's seed, $2 = hostname for the HA prompt or "", $3.. = answers; sets RC and SEED
run() {
    local seed=$1 host=$2 ; shift 2
    RC=0
    printf '%s\n' "$@" > "$WORK/in"
    "$WORK/prompt" "$seed" ${host:+"$host"} < "$WORK/in" > "$WORK/out" || RC=$?
    SEED=$(sed -n 's/^RESULT=\[\(.*\)\]$/\1/p' "$WORK/out")
}
ok() { echo "  ok  $1" ; }

# role 1 control: external, management, storage, region, SEED, cidr
CTRL=(1 "" IF.1 IF.1 "")
# role 3 storage: controller, ip, management, storage, region, SEED
STOR=(3 c1 10.0.0.1 IF.1 IF.1 "")
HOSTS=(1 vc 10.0.0.9 c1,c2,c3 10.0.0.1,10.0.0.2,10.0.0.3)

# ---- first control ----
reset
run "" "" "${CTRL[@]}" "" ""
echo "$SEED" | grep -qE "^$UUID$" || fail "Enter did not take a generated seed: [$SEED]"
grep -q "Secret seed: $SEED" "$WORK/out" || fail "the generated seed was not shown"
[ "$(stat -c %a "$STATE/cube_seed_generated")" = 600 ] || fail "the generated seed is readable by others"
FIRST=$SEED
ok "Enter takes a generated seed"

run "" "" "${CTRL[@]}" "" ""
[ "$SEED" = "$FIRST" ] || fail "a repeated setup offered another seed"
ok "a repeated setup offers the same seed"

reset
run "" "" "${CTRL[@]}" "" ""
[ "$SEED" != "$FIRST" ] || fail "two installs generated the same seed"
ok "another install generates another seed"

run "" "" "${CTRL[@]}" mine ""
[ "$SEED" = mine ] || fail "the typed seed was not taken"
ok "a typed seed is taken"

run typed-before "" "${CTRL[@]}" "" ""
[ "$SEED" = typed-before ] || fail "the seed entered before was not offered"
ok "the seed entered before is offered again"

rm -rf "$STATE"
run "" "" "${CTRL[@]}" "" "   " kept ""
[ "$SEED" = kept ] || fail "a seed that cannot be recorded was used"
ok "no state directory: asks for a seed"

# ---- a node of another control ----
reset
run "" "" "${STOR[@]}" "" "  " peer-seed
[ "$SEED" = peer-seed ] || fail "storage role: [$SEED]"
[ "$(grep -c 'cannot be empty' "$WORK/out")" = 2 ] || fail "storage role: did not ask again"
[ ! -e "$STATE/cube_seed_generated" ] || fail "storage role: generated a seed"
ok "storage role: no default, asks until a seed is typed"

run "" "" "${CTRL[@]}" "" "" ; GEN=$SEED
run "$GEN" "" "${STOR[@]}" "" peer-seed
[ "$SEED" = peer-seed ] || fail "role changed to storage: the generated seed was offered"
ok "role changed to storage: the generated seed is not offered"

run "" "" "${STOR[@]}"
[ "$RC" -ne 0 ] || fail "end of input: accepted"
ok "end of input cancels"

# ---- HA controls ----
reset
run "" c1 "${CTRL[@]}" "" "" "${HOSTS[@]}"
echo "$SEED" | grep -qE "^$UUID$" || fail "first HA control: [$SEED]"
ok "first HA control keeps the generated seed"

run "" c2 "${CTRL[@]}" "" "" "${HOSTS[@]}" "" peer-seed
[ "$SEED" = peer-seed ] || fail "second HA control: [$SEED]"
grep -q "joins the cluster of c1" "$WORK/out" || fail "second HA control: not told why"
ok "second HA control must type the seed"

run "" c2 "${CTRL[@]}" typed "" "${HOSTS[@]}"
[ "$SEED" = typed ] || fail "second HA control, typed: [$SEED]"
ok "second HA control with a typed seed is not asked again"

# ---- existing clusters ----
reset ; touch "$STATE/configured"
run "" "" "${CTRL[@]}" "" ""
[ "$RC" -eq 0 ] && [ -z "$SEED" ] || fail "set up with an empty seed: became [$SEED]"
[ ! -e "$STATE/cube_seed_generated" ] || fail "set up: generated a seed"
run old "" "${CTRL[@]}" "" ""
[ "$SEED" = old ] || fail "set up: Enter changed the seed to [$SEED]"
ok "a node that is set up keeps its seed, empty or not"

reset ; touch "$STATE/cube_seed_empty_ok"
run "" "" "${CTRL[@]}" "" ""
[ "$RC" -eq 0 ] && [ -z "$SEED" ] || fail "empty seed allowed, control: [$SEED]"
run "" "" "${STOR[@]}" ""
[ "$RC" -eq 0 ] && [ -z "$SEED" ] || fail "empty seed allowed, storage: [$SEED]"
ok "a new node of an empty-seed cluster, with the opt-in"
