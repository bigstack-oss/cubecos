#
# TEST - which secret seed a commit may carry (#1500). `hex_config validate` runs
# the parse and validate steps of a commit and nothing else.
#
#   1. a new node: an empty or absent seed is refused, with the reason printed
#   2. a new node: a seed, no role yet, or the empty-seed opt-in pass
#   3. a node that is set up keeps its empty seed
#   4. a seed generated on this node is refused when the node joins a cluster
#

STATE=/etc/appliance/state

fail() { echo "FAIL: $1" ; cat /tmp/validate.log ; exit 1 ; }

# $1 = case name, $2 = pass or the text of the refusal, $3.. = settings lines
check() {
    local name=$1 want=$2 rc ; shift 2
    printf '%s\n' "$@" > /tmp/settings.txt
    rc=0
    ./hex_config validate /tmp/settings.txt > /tmp/validate.log 2>&1 || rc=$?
    if [ "$want" = pass ] ; then
        [ $rc -eq 0 ] || fail "$name: refused"
    else
        [ $rc -ne 0 ] || fail "$name: accepted"
        grep -q "$want" /tmp/validate.log || fail "$name: refused without \"$want\""
    fi
    echo "  ok  $name"
}

EMPTY="is empty: a new node needs a cluster secret seed"
JOIN="was generated on this node, but this node joins a cluster"
HA="cubesys.ha = true
cubesys.control.hosts = c1,c2,c3"

# ---- new node ----
check "new, empty seed" "$EMPTY" "cubesys.role = control-converged" "cubesys.seed = "
check "new, no seed" "$EMPTY" "cubesys.role = compute"
check "new, a seed" pass "cubesys.role = control-converged" "cubesys.seed = abc"
check "no role yet" pass "cubesys.role = undef"
touch $STATE/cube_seed_empty_ok
check "new, empty seed allowed" pass "cubesys.role = compute" "cubesys.seed = "
rm -f $STATE/cube_seed_empty_ok

# ---- node that is set up ----
touch $STATE/configured
check "set up, empty seed" pass "cubesys.role = control-converged" "cubesys.seed = "
rm -f $STATE/configured

# ---- generated seed ----
echo gen-1 > $STATE/cube_seed_generated
check "single control, generated" pass "net.hostname = c1" "cubesys.role = control-converged" "cubesys.seed = gen-1"
check "first control, generated" pass "net.hostname = c1" "cubesys.role = control" "cubesys.seed = gen-1" "$HA"
check "second control, generated" "$JOIN" "net.hostname = c2" "cubesys.role = control" "cubesys.seed = gen-1" "$HA"
check "second control, typed" pass "net.hostname = c2" "cubesys.role = control" "cubesys.seed = gen-0" "$HA"
check "compute, generated" "$JOIN" "net.hostname = p1" "cubesys.role = compute" "cubesys.seed = gen-1"
