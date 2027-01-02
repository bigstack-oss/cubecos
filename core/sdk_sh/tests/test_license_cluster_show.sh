#!/bin/bash
#
# Unit test for the cluster-wide license commands in ../modules.pre/sdk_license.sh (#1384):
#   license_cluster_show / license_cluster_check -- a node that gives no answer is reported,
#       and the JSON stays one readable list whatever a node answers
#   license_cluster_import -- cube-cos-api on every control is told, even when the license
#       lands on no control
#
# Self-contained: ssh, scp, cubectl, hostname and hex_sdk are mocks.
# Run: bash test_license_cluster_show.sh
#
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="$DIR/../modules.pre/sdk_license.sh"
for c in jq zip unzip ; do
    command -v $c >/dev/null || { echo "SKIP: $c not installed" ; exit 0 ; }
done

T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin" "$T/store"
: > "$T/calls"

export T PATH="$T/bin:$PATH"
# cc1 is this node. Answers live in $T/ans.<node>; no file: ssh fails. The remote
# command of a notify runs in $T/root.<node>.
cat > "$T/bin/ssh" <<'EOS'
#!/bin/bash
while [ "$1" = -o ] ; do shift 2 ; done
h=${1#root@} ; shift
echo "ssh $h $*" >> $T/calls
[ -f $T/ans.$h ] || exit 255
case "$*" in
    *license_show*|*"-v license_check"*) cat $T/ans.$h ;;
    *hex_cfg\ license_check*) exit $(cat $T/check.$h) ;;
    *.license_changed*) sh -c "${*//$T\/update/$T/root.$h}" ;;
esac
EOS
cat > "$T/bin/hex_sdk" <<'EOS'
#!/bin/bash
cat $T/ans.cc1
EOS
cat > "$T/bin/hex_cfg" <<'EOS'
#!/bin/bash
exit $(cat $T/check.cc1)
EOS
cat > "$T/bin/cubectl" <<'EOS'
#!/bin/bash
nodes="cc1 cc2 cp1"
case "$*" in *"-r control"*) nodes="cc1 cc2" ;; esac
[ ! -e $T/no_nodes ] || nodes=
for n in $nodes ; do echo "{\"hostname\":\"$n\"}" ; done | jq -s .
EOS
printf '#!/bin/bash\necho cc1\n' > "$T/bin/hostname"
printf '#!/bin/bash\nexit 0\n' > "$T/bin/scp"
printf '#!/bin/bash\nexit 1\n' > "$T/bin/ping"
chmod +x "$T"/bin/*

PROG=test
HOSTNAME=cc1
HEX_SDK=$T/bin/hex_sdk
HEX_CFG=$T/bin/hex_cfg
source "$SRC"
LICENSE_DIR=$T/update
LICENSE_STAGE=$T/license_import

pass=0 fail=0
ck(){ [ "$1" = "$2" ] && pass=$((pass+1)) || { fail=$((fail+1)); echo "FAIL: $3 -> got '$1' want '$2'"; }; }
row(){ echo "{ \"hostname\": \"$1\", \"serial\": \"S$1\", \"check\": 1, \"date\": \"d\", \"days\": 9 }" > "$T/ans.$1"; }

# ---- show, JSON ----
FORMAT=json
row cc1 ; row cc2 ; row cp1
out=$(license_cluster_show def)
ck "$(echo "$out" | jq -c 'map([.hostname,.check])')" '[["cc1",1],["cc2",1],["cp1",1]]' "every node answers, ping blocked"

rm -f "$T/ans.cp1"
out=$(license_cluster_show def)
ck "$(echo "$out" | jq -c 'map([.hostname,.check])')" '[["cc1",1],["cc2",1],["cp1",250]]' "a node without an answer is listed"
ck "$(echo "$out" | jq -r '.[2].error')" "Node did not answer, license state is unknown" "and says why"
# what cube-cos-api reads: strings, an int check, and no date for "no license here"
ck "$(echo "$out" | jq -c '.[2] | [(.hostname|type),(.serial|type),(.check|type),has("date")]')" \
    '["string","string","number",false]' "the row has the types cube-cos-api parses"

: > "$T/ans.cc2" ; row cp1
ck "$(license_cluster_show def | jq -c 'map(.check)')" '[1,250,1]' "an empty answer keeps the list readable"
echo '{ "hostname": "cc2", "name": "a "quoted" name" }' > "$T/ans.cc2"
ck "$(license_cluster_show def | jq -c 'map(.check)')" '[1,250,1]' "a malformed answer keeps the list readable"

touch "$T/no_nodes"
ck "$(license_cluster_show def)" "[]" "no node list: an empty list"
rm -f "$T/no_nodes"

# ---- show and check, text ----
FORMAT=
echo "hostname: cc1" > "$T/ans.cc1" ; echo "hostname: cc2" > "$T/ans.cc2" ; rm -f "$T/ans.cp1"
for fn in license_cluster_show license_cluster_check ; do
    out=$($fn def)
    ck "$(echo "$out" | grep '^hostname' | xargs)" "hostname: cc1 hostname: cc2 hostname: cp1" "$fn: every node is named"
    ck "$(echo "$out" | grep -A1 'hostname: cp1' | grep -c 'Node did not answer')" 1 "$fn: cp1 did not answer"
done

# ---- import ----
printf 'license.name=n\nproduct=CubeCOS\n' > "$T/n.dat" ; echo s > "$T/n.sig"
( cd "$T" && zip -q store/n.license n.dat n.sig )
touch "$T/ans.cp1"
mkdir -p "$T/root.cc2" "$T/update"

echo 253 > "$T/check.cc1" ; echo 253 > "$T/check.cc2" ; echo 1 > "$T/check.cp1"
license_cluster_import "$T/store" n >/dev/null
ck "$?" 0 "a license for the compute only is imported"
ck "$(ls "$T/update" | wc -l)" 0 "the control got no license file"
ck "$(ls -A "$T/update")" .license_changed "this control is told"
ck "$(ls -A "$T/root.cc2")" .license_changed "the other control is told"
ck "$(grep -c 'ssh cp1 .*license_changed' "$T/calls")" 0 "a compute is not"

rm -f "$T/update/.license_changed"
echo 253 > "$T/check.cp1"
license_cluster_import "$T/store" n >/dev/null
ck "$?" 253 "a license for no node is refused"
ck "$(ls -A "$T/update")" "" "nothing imported: no control is told"

echo "passed=$pass failed=$fail"
[ $fail -eq 0 ]
