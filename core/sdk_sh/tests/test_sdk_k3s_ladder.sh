#!/bin/bash
#
# Unit test for the k3s and rancher minor-by-minor upgrade in ../modules/sdk_k3s.sh:
# k3s_upgrade_ladder steps every server up one minor at a time, one server at a time, and
# rancher one minor at a time between, each inside the other's support; it holds rancher for
# downstream clusters it would leave unsupported unless forced, stops at the first step that
# does not settle, and commits k3s and rancher once both run the image's releases. k3s_step
# swaps one node's binary and records it in the node's git. Also checks power_roll_advance
# (../modules/sdk_power.sh) calls it at the end of a roll, before the job is marked done.
#
# Self-contained: extracts just these functions and mocks k3s, etcdctl, hostname, hex_tuning,
# remote_run, systemctl, helm and cubectl, so it needs no cluster. A node's k3s version lives
# in $T/ver/<node>, the rancher release in $T/rancher and downstream clusters in
# $T/downstream; the image's k3s binaries are scripts that print their version, its rancher
# charts real ones with only a Chart.yaml. $T/trace records each step in order.
# Run: bash test_sdk_k3s_ladder.sh
#
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="$DIR/../modules/sdk_k3s.sh"
POWER="$DIR/../modules/sdk_power.sh"
T=$(mktemp -d)
trap 'rm -rf $T' EXIT

for fn in _k3s_minor _k3s_bin_version _k3s_next_release _k3s_wait_settled k3s_step k3s_upgrade_ladder \
          _k3s_ladder_say _k3s_ladder_fail _k3s_upgrade_ladder_run \
          _rancher_minor _rancher_chart_version _rancher_kube_cap _rancher_final_chart _rancher_chart_for_minor \
          _rancher_deployed _rancher_downstream_behind _rancher_clear_pending_charts \
          _rancher_rolled_out _rancher_charts_deployed _rancher_settled _rancher_serving _rancher_wait rancher_step \
          k3s_prune_images _rancher_prune_images ; do
    body="$(awk -v f="^${fn}\\\\(\\\\)" '$0~f{p=1} p{print} p&&/^}/{exit}' "$SRC")"
    [ -n "$body" ] || { echo "FAIL: $fn not extracted"; exit 1; }
    eval "$body"
done

K3S_BIN=$T/usr/local/bin/k3s
K3S_FINAL_BIN=$T/opt/k3s/k3s
K3S_LADDER_DIR=$T/opt/k3s/ladder
K3S_VERSION_FILE=$T/cube-k3s-version
K3S_STEP_TIMEOUT=3
K3S_STEP_POLL=1
HEX_SDK=hex_sdk
SETTINGS_TXT=$T/settings.txt
RANCHER_NONE=$T/no-rancher
RANCHER_DATA_DIR=$RANCHER_NONE
RANCHER_LADDER_DIR=$RANCHER_NONE/ladder
RANCHER_NS=cattle-system
RREPO=localhost:5080/bigstack/rancher
RANCHER_STEP_TIMEOUT=3
RANCHER_MANAGED_CHARTS="fleet rancher-webhook rancher-turtles"
K3S_KUBECONFIG=/etc/rancher/k3s/k3s.yaml
K3S_LADDER_LOCK=$T/lock/ladder
FINAL=v1.32.13+k3s1
LADDER="v1.27.16+k3s1 v1.28.15+k3s1 v1.29.15+k3s1 v1.30.14+k3s2 v1.31.14+k3s1"

LOG=$T/log
pass=0 fail=0
chk(){ if [ "$2" = "$3" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $1: got [$2] want [$3]"; fi; }
saw(){ grep -qe "$1" "$LOG" && echo y || echo n; }
count(){ grep -ce "$1" "$LOG" ; }

# --- the image: a fake k3s binary per release
fakebin(){ mkdir -p "$(dirname $1)" ; printf '#!/bin/sh\necho "k3s version %s (0000000)"\n' "$2" > $1 ; chmod +x $1 ; }
fakebin $K3S_FINAL_BIN $FINAL
for v in $LADDER ; do fakebin $K3S_LADDER_DIR/$v/k3s $v ; done

# --- mocks
log_info(){ echo "info $*" >> "$LOG" ; }
log_error(){ echo "error $*" >> "$LOG" ; }
log_warning(){ echo "warning $*" >> "$LOG" ; }
hex_sdk(){ echo "hex_sdk $*" >> "$LOG" ; return ${GITPUSH_RC:-0} ; }
git(){ [ "${HASCOMMIT:-y}" = y ] ; }
mkdir -p $T/bin && cat > $T/bin/hex_tuning <<'EOS'
v=$(awk -F' = ' -v k="$2" '$1==k{print $2}' "$1")
eval "T_$(echo $2 | tr . _)=\"\$v\""
EOS
PATH=$T/bin:$PATH
SELF=cc1
NODES=""
STUCK=""        # nodes that never report Ready after a step
FAILSTEP=""     # nodes whose remote k3s_step returns non-zero
is_control_node(){ return 0 ; }
hostname(){ echo $SELF ; }
sleep(){ : ; }
etcdctl(){ return 0 ; }
ip(){ echo "2: eth0    inet $MYIP/24 brd 10.0.0.255 scope global eth0" ; }
cubectl(){ echo "cubectl $*" >> "$LOG" ; }
timeout(){ shift ; "$@" ; }
systemctl(){ echo "systemctl $*" >> "$LOG" ; setver $SELF "$(_k3s_bin_version $K3S_BIN)" ; trace "K$(_k3s_minor $(cat $T/ver/$SELF))@$SELF" ; }
k3s(){
    case "$*" in
        "kubectl get nodes -l node-role.kubernetes.io/control-plane -o json")
            for n in $NODES ; do printf '%s %s\n' $n "$(cat $T/ver/$n)" ; done |
                jq -Rn '{items: [inputs | split(" ") | {metadata: {name: .[0]}, status: {nodeInfo: {kubeletVersion: .[1]}}}]}' ;;
        "kubectl get node "*)
            local n=$4 ready=True
            case " $STUCK " in *" $n "*) ready=False ;; esac
            echo "$(cat $T/ver/$n) $ready" ;;
        "kubectl get --raw=/readyz") return 0 ;;
        "kubectl -n cattle-system get secret -l owner=helm,name=rancher,status=deployed "*)
            [ -e $T/rancher ] || return 0
            printf '{"chart":{"metadata":{"kubeVersion":"< 1.%s.0-0"}}}' $(( $(_rancher_minor $(rver)) + 22 )) |
                gzip | base64 -w0 | base64 -w0 ;;
        "kubectl -n cattle-system get deploy rancher -o jsonpath={.spec.replicas}") [ "$REPLICASFAIL" != y ] && echo 3 ;;
        "kubectl -n cattle-system get deploy rancher -o jsonpath={.spec.template.spec.containers"*) echo "$RREPO:v$(rver)" ;;
        "crictl images -o json")
            # This node's images: every rancher release it has run, by tag, and one of another name
            jq -Rn '{images: ([inputs | {repoTags: [.]}] + [{repoTags: []}, {repoTags: ["localhost:5080/bigstack/rancher-x:v1"]}])}' $T/images ;;
        "crictl --timeout 120s rmi "*)
            echo "rmi ${*:5}" >> "$LOG" ; [ "$RMIFAIL" != y ] || return 1
            local i ; for i in "${@:5}" ; do sed -i "\\#^$i\$#d" $T/images ; done ;;
        "kubectl -n cattle-system patch deploy/rancher "*) echo "patch deploy/rancher ${*: -1}" >> "$LOG" ;;
        "kubectl -n cattle-system rollout status deploy/rancher --timeout=1s") return 0 ;;
        "kubectl -n cattle-system create secret generic cube-ladder-probe --dry-run=server")
            # The webhook refuses the first $T/webhook-down requests
            local down=$(cat $T/webhook-down)
            [ "$down" -gt 0 ] || return 0
            echo $((down - 1)) > $T/webhook-down
            echo "webhook refused" >> "$LOG"
            return 1 ;;
        "kubectl get secret -A -l owner=helm,name in (fleet,rancher-webhook,rancher-turtles,fleet-crd),status in (pending-"*)
            [ -e $T/stuck ] && [ -e $T/rancher ] && echo "cattle-fleet-system fleet.v2" ; return 0 ;;
        "kubectl -n cattle-system get pods -o json")
            # Of a done job and a proxy left behind, only the helm container counts. The one
            # that upgrades the chart still runs for the first $T/helm-busy looks.
            [ "$PODSFAIL" != y ] || return 1
            local busy=$(cat $T/helm-busy) state='{"terminated":{"exitCode":255}}'
            if [ "$busy" -gt 0 ] ; then
                echo $((busy - 1)) > $T/helm-busy ; echo "helm job runs" >> "$LOG" ; state='{"running":{}}'
            fi
            printf '{"items":[{"metadata":{"name":"rancher-1"},"status":{"phase":"Running"}},
                {"metadata":{"name":"helm-operation-a"},"status":{"phase":"Succeeded"}},
                {"metadata":{"name":"helm-operation-b"},"status":{"phase":"Running","containerStatuses":[
                    {"name":"helm","state":%s},{"name":"proxy","state":{"running":{}}}]}}]}' "$state" ;;
        "kubectl -n cattle-fleet-system delete secret fleet.v2") echo "cleared fleet.v2" >> "$LOG" ; rm -f $T/stuck ;;
        "kubectl annotate --overwrite clusterrepos.catalog.cattle.io rancher-charts "*) echo "retry charts" >> "$LOG" ;;
        "kubectl get setting server-version -o jsonpath={.value}") echo "v$(rver)" ;;
        "kubectl get setting fleet-version --ignore-not-found -o json")
            [ "$SETTINGFAIL" != y ] || return 1
            printf '{"value":"","default":"%s"}' "f$(rver)" ;;
        "kubectl get setting "*" --ignore-not-found -o json") return 0 ;;
        "kubectl get clusters.management.cattle.io -o json")
            [ "$LISTFAIL" = y ] && return 1
            { echo "local local v0 True" ; cat $T/downstream ; } |
                jq -Rn '{items: [inputs | split(" ") | {metadata: {name: .[0]}, spec: {displayName: .[1]},
                         status: {version: {gitVersion: .[2]}, conditions: [{type: "Ready", status: .[3]}]}}]}' ;;
        *) echo "unexpected k3s $*" >> "$LOG" ; return 1 ;;
    esac
}
remote_run(){
    echo "remote $1 $2" >> "$LOG"
    case "$2" in
        *" k3s_step "*)
            case " $FAILSTEP " in *" $1 "*) return 1 ;; esac
            setver $1 "${2##* }" ; trace "K$(_k3s_minor ${2##* })@$1" ;;
    esac
    return 0
}
# The rancher release, in $T/rancher as "<version> <status>"; the fleet release it deploys
# lags one version behind with FLEETLAG=y
rver(){ awk '{print $1}' $T/rancher ; }
trace(){ printf '%s ' "$1" >> $T/trace ; }
helm(){
    shift 2   # --kubeconfig <file>
    case "$*" in
        "list -n cattle-system -a -f ^rancher\$ -o json")
            [ "$HELMFAIL" != y ] || return 1
            [ -e $T/rancher ] && awk '{printf "[{\"chart\":\"rancher-%s\",\"status\":\"%s\"}]", $1, $2}' $T/rancher || echo "[]" ;;
        "list -A -o json")
            local f="f$(rver)" ; [ "$FLEETLAG" = y ] || [ -e $T/stuck ] && f=fold
            printf '[{"name":"fleet","chart":"fleet-%s","status":"deployed"}]' "$f" ;;
        "upgrade rancher "*)
            local v=$(_rancher_chart_version $3)
            echo "helm upgrade $(basename $3) $*" >> "$LOG"
            echo "$v deployed" > $T/rancher
            echo "$RREPO:v$v" >> $T/images
            trace "R$(_rancher_minor $v)" ;;
        *) echo "unexpected helm $*" >> "$LOG" ; return 1 ;;
    esac
}

# Per-node version, and the widest minor spread seen across the servers at any point
setver(){
    echo "$2" > $T/ver/$1
    local spread=$(for n in $NODES ; do _k3s_minor "$(cat $T/ver/$n)" ; done | sort -n | awk 'NR==1{lo=$1} {hi=$1} END{print hi-lo}')
    [ "$spread" -le "$(cat $T/spread)" ] || echo $spread > $T/spread
}
cluster(){   # <ha> <self-is-vip> <node>=<version>...
    : > "$LOG" ; rm -rf $T/ver ; mkdir -p $T/ver ; echo 0 > $T/spread ; rm -f $K3S_VERSION_FILE
    printf 'cubesys.ha = %s\ncubesys.control.vip = 10.0.0.100\n' "$1" > $SETTINGS_TXT
    [ "$2" = y ] && MYIP=10.0.0.100 || MYIP=10.0.0.1
    shift 2
    NODES="" STUCK="" FAILSTEP=""
    GITPUSH_RC=0 HASCOMMIT=y
    LISTFAIL="" FLEETLAG="" RMIFAIL="" PODSFAIL="" SETTINGFAIL="" HELMFAIL="" REPLICASFAIL=""
    echo "$RREPO:v2.11.19" > $T/images
    echo 0 > $T/webhook-down ; echo 0 > $T/helm-busy ; rm -f $T/stuck
    rm -f $T/rancher ; : > $T/downstream ; : > $T/trace
    local nv
    for nv in "$@" ; do NODES="$NODES ${nv%%=*}" ; echo "${nv#*=}" > $T/ver/${nv%%=*} ; done
    fakebin $K3S_BIN "$(cat $T/ver/$SELF)"
    setver $SELF "$(cat $T/ver/$SELF)"
}
vers(){ for n in $NODES ; do printf '%s ' "$(cat $T/ver/$n)" ; done | sed 's/ $//' ; }

# 1. every server already runs the image's release: nothing to do
cluster true y cc1=$FINAL cc2=$FINAL cc3=$FINAL
k3s_upgrade_ladder >$T/out 2>&1 ; rc=$?
chk "1 rc"                         "$rc" "0"
chk "1 no step"                    "$(saw 'remote\|systemctl')" "n"
chk "1 no commit"                  "$(saw 'cubectl')" "n"

# 2. HA, versions mixed one minor apart: one server at a time, never more than one minor apart
cluster true y cc1=v1.28.15+k3s1 cc2=v1.27.16+k3s1 cc3=v1.27.16+k3s1
k3s_upgrade_ladder >$T/out 2>&1 ; rc=$?
chk "2 rc"                         "$rc" "0"
chk "2 all final"                  "$(vers)" "$FINAL $FINAL $FINAL"
chk "2 spread <= 1 minor"          "$(cat $T/spread)" "1"
chk "2 first step cc2 to 1.28"     "$(grep -m1 -e '^remote\|^systemctl' $LOG)" "remote cc2 hex_sdk k3s_step v1.28.15+k3s1"
chk "2 steps: 2 + 3 x 4"           "$(count '^remote .* k3s_step\|^systemctl restart')" "14"
chk "2 self stepped locally"       "$(saw '^remote cc1')" "n"
chk "2 commits k3s last"           "$(tail -1 $LOG)" "cubectl config commit k3s"
chk "2 self records final"         "$(cat $K3S_VERSION_FILE)" "$FINAL"

# 3a. a server that does not settle stops the ladder: later servers untouched, no commit
cluster true y cc1=v1.27.16+k3s1 cc2=v1.27.16+k3s1 cc3=v1.27.16+k3s1
STUCK=cc2
k3s_upgrade_ladder >$T/out 2>&1 ; rc=$?
chk "3a rc"                        "$([ $rc -ne 0 ] && echo nonzero)" "nonzero"
chk "3a cc3 untouched"             "$(saw '^remote cc3')" "n"
chk "3a no commit"                 "$(saw 'cubectl')" "n"
chk "3a says which"                "$(saw 'error k3s_upgrade_ladder: cc2 not settled on v1.28.15+k3s1')" "y"
chk "3a spread <= 1 minor"         "$(cat $T/spread)" "1"

# 3b. a server whose k3s_step fails stops it the same way
cluster true y cc1=v1.27.16+k3s1 cc2=v1.27.16+k3s1 cc3=v1.27.16+k3s1
FAILSTEP=cc2
k3s_upgrade_ladder >$T/out 2>&1 ; rc=$?
chk "3b rc"                        "$([ $rc -ne 0 ] && echo nonzero)" "nonzero"
chk "3b cc3 untouched"             "$(saw '^remote cc3')" "n"
chk "3b no commit"                 "$(saw 'cubectl')" "n"
chk "3b says which"                "$(saw 'error k3s_upgrade_ladder: k3s_step v1.28.15+k3s1 failed on cc2')" "y"

# 4. single node: climbs to the end on its own, then commits k3s -- unless told not to
cluster false n cc1=v1.27.16+k3s1
k3s_upgrade_ladder >$T/out 2>&1 ; rc=$?
chk "4 rc"                         "$rc" "0"
chk "4 final"                      "$(vers)" "$FINAL"
chk "4 one restart per minor"      "$(count '^systemctl restart k3s')" "5"
chk "4 records each step"          "$(count '^hex_sdk git_push k3s ')" "5"
chk "4 no remote"                  "$(saw '^remote')" "n"
chk "4 commits k3s last"           "$(tail -1 $LOG)" "cubectl config commit k3s"
cluster false n cc1=v1.27.16+k3s1
k3s_upgrade_ladder nocommit >$T/out 2>&1 ; rc=$?
chk "4 nocommit rc"                "$rc" "0"
chk "4 nocommit final"             "$(vers)" "$FINAL"
chk "4 nocommit no commit"         "$(saw 'cubectl')" "n"

# 5. k3s_step to the version it already runs: no restart, record written
cluster false n cc1=v1.30.14+k3s2
k3s_step v1.30.14+k3s2 ; rc=$?
chk "5 rc"                         "$rc" "0"
chk "5 no restart"                 "$(saw 'systemctl')" "n"
chk "5 recorded"                   "$(cat $K3S_VERSION_FILE)" "v1.30.14+k3s2"

# 6. k3s_step to a release the image does not ship
cluster false n cc1=v1.30.14+k3s2
k3s_step v1.29.1+k3s1 ; rc=$?
chk "6 rc"                         "$rc" "1"
chk "6 no restart"                 "$(saw 'systemctl')" "n"
chk "6 not recorded"               "$([ -e $K3S_VERSION_FILE ] && echo y || echo n)" "n"

# 7. HA, not the VIP holder: hands the whole run to it
cluster true n cc1=v1.27.16+k3s1 cc2=v1.27.16+k3s1
k3s_upgrade_ladder >$T/out 2>&1 ; rc=$?
chk "7 rc"                         "$rc" "0"
chk "7 forwarded"                  "$(cat $LOG)" "remote 10.0.0.100 hex_sdk k3s_upgrade_ladder "

# 8. the image misses a minor on the way: refuses rather than skip one
mv $K3S_LADDER_DIR/v1.29.15+k3s1 $T/held
cluster false n cc1=v1.28.15+k3s1
k3s_upgrade_ladder >$T/out 2>&1 ; rc=$?
mv $T/held $K3S_LADDER_DIR/v1.29.15+k3s1
chk "8 rc"                         "$rc" "1"
chk "8 not stepped"                "$(vers)" "v1.28.15+k3s1"
chk "8 says why"                   "$(saw 'ships no v1.29 to step up from v1.28')" "y"

# 9. power_roll_advance runs it at the end of a roll, after the other end-of-roll steps and
#    before the job is marked done
pra="$(awk '/^power_roll_advance\(\)/{p=1} p{print} p&&/^}/{exit}' "$POWER")"
at(){ grep -nF -m1 -e "$1" <<< "$pra" | cut -d: -f1 ; }
call='remote_run $master "$HEX_SDK k3s_upgrade_ladder"'
ladder=$(at "$call") ; done_=$(at '_power_roll_set_str state done')
chk "9 hook present"               "$([ -n "$ladder" ] && echo y || echo n)" "y"
chk "9 after rabbitmq_ticktime"    "$([ "${ladder:-0}" -gt "$(at 'rabbitmq_ticktime')" ] && echo y || echo n)" "y"
chk "9 before state done"          "$([ "${ladder:-999999}" -lt "$done_" ] && echo y || echo n)" "y"
chk "9 on the VIP holder"          "$(grep -cF "$call" <<< "$pra")" "1"

# 10. k3s_step records the binary in the node's git after restarting k3s
cluster false n cc1=v1.30.14+k3s2
k3s_step v1.31.14+k3s1 ; rc=$?
chk "10 rc"                        "$rc" "0"
chk "10 git push"                  "$(saw '^hex_sdk git_push k3s v1.31.14+k3s1$')" "y"
restart=$(grep -n '^systemctl restart k3s$' "$LOG" | cut -d: -f1)
record=$(grep -n '^hex_sdk git_push k3s v1.31.14+k3s1$' "$LOG" | cut -d: -f1)
chk "10 records after restart"     "$([ "${record:-0}" -gt "${restart:-0}" ] && echo y || echo n)" "y"

# 11. no git commit yet: the first commit will take in the swapped binary
cluster false n cc1=v1.30.14+k3s2
HASCOMMIT=n
k3s_step v1.31.14+k3s1 ; rc=$?
chk "11 rc"                        "$rc" "0"
chk "11 no git push"               "$(saw '^hex_sdk git_push')" "n"
chk "11 recorded"                  "$(cat $K3S_VERSION_FILE)" "v1.31.14+k3s1"

# 12. a failed git push logs how to record it by hand and does not fail the step
cluster false n cc1=v1.30.14+k3s2
GITPUSH_RC=1
k3s_step v1.31.14+k3s1 ; rc=$?
chk "12 rc"                        "$rc" "0"
chk "12 says which"                "$(saw "error k3s_step: k3s v1.31.14+k3s1 not recorded in cc1's git")" "y"
chk "12 recorded"                  "$(cat $K3S_VERSION_FILE)" "v1.31.14+k3s1"

# 13. a node that never becomes Ready does not record the binary in git
cluster false n cc1=v1.30.14+k3s2
STUCK=cc1
k3s_step v1.31.14+k3s1 ; rc=$?
chk "13 rc"                        "$rc" "1"
chk "13 no git push"               "$(saw '^hex_sdk git_push')" "n"

# --- rancher with k3s: an image that runs k3s 1.35 and rancher 2.16, shipping each minor
#     between them and what the last release ran (k3s 1.32, rancher 2.11)
K3S_FINAL_BIN=$T/k2/opt/k3s/k3s
K3S_LADDER_DIR=$T/k2/opt/k3s/ladder
FINAL=v1.35.12+k3s1
fakebin $K3S_FINAL_BIN $FINAL
for v in v1.32.13+k3s1 v1.33.13+k3s2 v1.34.13+k3s1 ; do fakebin $K3S_LADDER_DIR/$v/k3s $v ; done
RIMG=$T/r/opt/rancher
fakechart(){   # <dir> <version>: a rancher chart capped as upstream caps it, 2.N under 1.(N+22)
    local d=$T/chart/$2
    mkdir -p $d/rancher $1
    printf 'apiVersion: v2\nname: rancher\nversion: %s\nappVersion: v%s\nkubeVersion: < 1.%s.0-0\n' \
        $2 $2 $(( $(_rancher_minor $2) + 22 )) > $d/rancher/Chart.yaml
    tar czf $1/rancher-$2.tgz -C $d rancher
}
fakechart $RIMG 2.16.0
for v in 2.12.17 2.13.13 2.14.9 2.15.5 ; do fakechart $RIMG/ladder/$v $v ; done
touch $RIMG/chart-values.yaml
withrancher(){ RANCHER_DATA_DIR=$RIMG ; RANCHER_LADDER_DIR=$RIMG/ladder ; echo "$1 deployed" > $T/rancher ; }
k133=v1.33.13+k3s2 k134=v1.34.13+k3s1
CLIMB="R12 R13 K34@cc1 K34@cc2 K34@cc3 R14 K35@cc1 K35@cc2 K35@cc3 R15 R16"
outsaw(){ grep -qe "$1" $T/out && echo y || echo n ; }

# 14. HA after a roll: k3s one minor past what rancher 2.11 supports. Each takes turns, each
#     inside the other's support, and both commit at the end
cluster true y cc1=$k133 cc2=$k133 cc3=$k133
withrancher 2.11.19
k3s_upgrade_ladder >$T/out 2>&1 ; rc=$?
chk "14 rc"                        "$rc" "0"
chk "14 order"                     "$(cat $T/trace)" "$CLIMB "
chk "14 all final"                 "$(vers) $(rver)" "$FINAL $FINAL $FINAL 2.16.0"
chk "14 spread <= 1 minor"         "$(cat $T/spread)" "1"
chk "14 values + replicas"         "$(saw 'helm upgrade rancher-2.13.13.tgz upgrade rancher .*/rancher-2.13.13.tgz -n cattle-system -f .*/chart-values.yaml --set replicas=3$')" "y"
chk "14 one pod at a time"         "$(count '^patch deploy/rancher {"spec":{"strategy":{"rollingUpdate":{"maxSurge":0,"maxUnavailable":1}}}}$')" "5"
chk "14 commits"                   "$(tail -2 $LOG | tr '\n' ';')" "cubectl config commit k3s;cubectl config commit rancher --force;"

# 15. a downstream cluster on 1.32 holds rancher at 2.13, the last that supports it: no
#     commit, rc 0, and it says which cluster and how to go on
cluster true y cc1=$k133 cc2=$k133 cc3=$k133
withrancher 2.11.19
echo "c-m-1 appfw v1.32.4+rke2r1 True" > $T/downstream
k3s_upgrade_ladder >$T/out 2>&1 ; rc=$?
chk "15 rc"                        "$rc" "0"
chk "15 order"                     "$(cat $T/trace)" "R12 R13 K34@cc1 K34@cc2 K34@cc3 "
chk "15 holds at 2.13"             "$(vers) $(rver)" "$k134 $k134 $k134 2.13.13"
chk "15 no commit"                 "$(saw 'cubectl')" "n"
chk "15 names it"                  "$(outsaw '^  appfw (c-m-1) v1.32.4+rke2r1 Ready=True$')" "y"
chk "15 says how"                  "$(outsaw "run 'k3s upgrade_continue'")" "y"
chk "15 logs it"                   "$(saw '^warning k3s_upgrade_ladder: rancher holds at 2.13.13')" "y"
# plan: the same answer, and nothing moves
: > $T/trace ; : > $LOG
k3s_upgrade_ladder plan >$T/out 2>&1 ; rc=$?
chk "15 plan rc"                   "$rc" "0"
chk "15 plan moves nothing"        "$(cat $T/trace)$(saw 'helm upgrade\|systemctl\|remote')" "n"
chk "15 plan says next"            "$(outsaw '^next: rancher 2.14.9, once these downstream clusters run Kubernetes v1.33 or later')" "y"
chk "15 plan says where"           "$(outsaw '^rancher: 2.13.13; this image runs 2.16.0$')" "y"
# its owner upgrades it to 1.33: on to the next hold, at 2.14 (2.15 supports 1.34 and up)
echo "c-m-1 appfw v1.33.13+rke2r2 True" > $T/downstream
: > $T/trace
k3s_upgrade_ladder >$T/out 2>&1 ; rc=$?
chk "15 continue rc"               "$rc" "0"
chk "15 continue order"            "$(cat $T/trace)" "R14 K35@cc1 K35@cc2 K35@cc3 "
chk "15 continue holds at 2.14"    "$(rver)" "2.14.9"
chk "15 continue no commit"        "$(saw 'cubectl')" "n"
# force: past it, said and logged, and both commit
: > $T/trace
k3s_upgrade_ladder force >$T/out 2>&1 ; rc=$?
chk "15 force rc"                  "$rc" "0"
chk "15 force order"               "$(cat $T/trace)" "R15 R16 "
chk "15 force says, each rung"     "$(grep -c '^forced past: appfw (c-m-1) v1.33.13+rke2r2 Ready=True$' $T/out)" "2"
chk "15 force logs"                "$(saw '^warning k3s_upgrade_ladder: forced past downstream cluster appfw')" "y"
chk "15 force commits"             "$(tail -2 $LOG | tr '\n' ';')" "cubectl config commit k3s;cubectl config commit rancher --force;"

# 16. a downstream cluster on a supported minor but not Ready holds it too, from the start
cluster true y cc1=$k133 cc2=$k133 cc3=$k133
withrancher 2.11.19
echo "c-m-2 gpu v1.35.11+rke2r1 False" > $T/downstream
k3s_upgrade_ladder >$T/out 2>&1 ; rc=$?
chk "16 rc"                        "$rc" "0"
chk "16 nothing moved"             "$(cat $T/trace)" ""
chk "16 names it"                  "$(outsaw '^  gpu (c-m-2) v1.35.11+rke2r1 Ready=False$')" "y"

# 17. rancher cannot list its downstream clusters: no proof they are fine, so it holds
cluster true y cc1=$k133 cc2=$k133 cc3=$k133
withrancher 2.11.19
LISTFAIL=y
k3s_upgrade_ladder >$T/out 2>&1 ; rc=$?
chk "17 rc"                        "$rc" "0"
chk "17 nothing moved"             "$(cat $T/trace)" ""
chk "17 says why"                  "$(outsaw 'rancher cannot list its downstream clusters')" "y"

# 18. rancher does not settle (fleet stays on the old chart): stops there, nothing after it
cluster true y cc1=$k133 cc2=$k133 cc3=$k133
withrancher 2.11.19
FLEETLAG=y
k3s_upgrade_ladder >$T/out 2>&1 ; rc=$?
chk "18 rc"                        "$([ $rc -ne 0 ] && echo nonzero)" "nonzero"
chk "18 stops at the first"        "$(cat $T/trace)" "R12 "
chk "18 no commit"                 "$(saw 'cubectl')" "n"
chk "18 says which"                "$(saw 'error rancher_step: rancher not settled on 2.12.17')" "y"

# 19. a rancher release helm left failed or pending: refuses to move anything
cluster true y cc1=$k133 cc2=$k133 cc3=$k133
echo "2.11.19 failed" > $T/rancher ; RANCHER_DATA_DIR=$RIMG ; RANCHER_LADDER_DIR=$RIMG/ladder
k3s_upgrade_ladder >$T/out 2>&1 ; rc=$?
chk "19 rc"                        "$rc" "1"
chk "19 nothing moved"             "$(cat $T/trace)" ""
chk "19 says why"                  "$(saw 'the rancher release 2.11.19 is failed, not deployed')" "y"

# 20. single node at its migration boot: the whole climb, no commit (the boot's own follow)
cluster false n cc1=$k133
withrancher 2.11.19
k3s_upgrade_ladder nocommit >$T/out 2>&1 ; rc=$?
chk "20 rc"                        "$rc" "0"
chk "20 order"                     "$(cat $T/trace)" "R12 R13 K34@cc1 R14 K35@cc1 R15 R16 "
chk "20 no commit"                 "$(saw 'cubectl')" "n"

# 21. no rancher release (it never got installed): k3s alone, and only k3s commits
cluster true y cc1=$k133 cc2=$k133 cc3=$k133
RANCHER_DATA_DIR=$RIMG ; RANCHER_LADDER_DIR=$RIMG/ladder
k3s_upgrade_ladder >$T/out 2>&1 ; rc=$?
chk "21 rc"                        "$rc" "0"
chk "21 order"                     "$(cat $T/trace)" "K34@cc1 K34@cc2 K34@cc3 K35@cc1 K35@cc2 K35@cc3 "
chk "21 commits k3s only"          "$(saw 'commit rancher')$(tail -1 $LOG)" "ncubectl config commit k3s"

# 22. the image misses a rancher minor on the way: refuses rather than skip one
mv $RIMG/ladder/2.13.13 $T/held-r
cluster true y cc1=$k133 cc2=$k133 cc3=$k133
withrancher 2.11.19
k3s_upgrade_ladder >$T/out 2>&1 ; rc=$?
mv $T/held-r $RIMG/ladder/2.13.13
chk "22 rc"                        "$rc" "1"
chk "22 up to the gap"             "$(cat $T/trace)" "R12 "
chk "22 says why"                  "$(saw 'ships no rancher 2.13 to step up from 2.12.17')" "y"

# 23. already final: nothing to do, no commit; plan says so
cluster true y cc1=$FINAL cc2=$FINAL cc3=$FINAL
withrancher 2.16.0
k3s_upgrade_ladder >$T/out 2>&1 ; rc=$?
chk "23 rc"                        "$rc" "0"
chk "23 nothing"                   "$(cat $T/trace)$(saw 'cubectl')" "n"
k3s_upgrade_ladder plan >$T/out 2>&1
chk "23 plan"                      "$(tail -1 $T/out)" "nothing to do"

# 24. a second run while one holds the lock refuses at once
cluster true y cc1=$k133 cc2=$k133 cc3=$k133
withrancher 2.11.19
mkdir -p $(dirname $K3S_LADDER_LOCK)
( flock -n 9 && command sleep 2 ) 9>$K3S_LADDER_LOCK &
command sleep 0.3
k3s_upgrade_ladder >$T/out 2>&1 ; rc=$?
wait
chk "24 rc"                        "$rc" "1"
chk "24 nothing moved"             "$(cat $T/trace)" ""
chk "24 says why"                  "$(saw 'error k3s_upgrade_ladder: already running')" "y"

# 25. a patch release on the same minor is the rancher commit's, not the ladder's
fakechart $T/r2/opt/rancher 2.16.1
cluster true y cc1=$FINAL cc2=$FINAL cc3=$FINAL
echo "2.16.0 deployed" > $T/rancher ; RANCHER_DATA_DIR=$T/r2/opt/rancher ; RANCHER_LADDER_DIR=$T/r2/opt/rancher/ladder
k3s_upgrade_ladder >$T/out 2>&1 ; rc=$?
chk "25 rc"                        "$rc" "0"
chk "25 left alone"                "$(cat $T/trace)$(saw 'helm upgrade\|cubectl')" "n"

# 26. rancher's webhook is not back yet after the boot: waits for it, then climbs as usual
cluster false n cc1=$k133
withrancher 2.11.19
echo 2 > $T/webhook-down
k3s_upgrade_ladder nocommit >$T/out 2>&1 ; rc=$?
chk "26 rc"                        "$rc" "0"
chk "26 waited"                    "$(count 'webhook refused')" "2"
chk "26 no upgrade before it"      "$(grep -e 'webhook refused\|helm upgrade' $LOG | sed -n 3p | cut -d' ' -f1,2)" "helm upgrade"
chk "26 order"                     "$(cat $T/trace)" "R12 R13 K34@cc1 R14 K35@cc1 R15 R16 "

# 27. it never comes back: no upgrade is tried, and the log says why
cluster false n cc1=$k133
withrancher 2.11.19
echo 1000 > $T/webhook-down
k3s_upgrade_ladder nocommit >$T/out 2>&1 ; rc=$?
chk "27 rc"                        "$rc" "1"
chk "27 nothing moved"             "$(cat $T/trace)$(saw 'helm upgrade')" "n"
chk "27 says why"                  "$(saw 'the running rancher or its webhook does not answer')" "y"

# 28. a k3s restart killed rancher's helm job, and rancher never retries a pending release:
# once no job runs, the ladder clears it and has rancher deploy its charts again
cluster false n cc1=$k133
withrancher 2.11.19
touch $T/stuck ; echo 1 > $T/helm-busy
k3s_upgrade_ladder nocommit >$T/out 2>&1 ; rc=$?
chk "28 rc"                        "$rc" "0"
chk "28 job first, once, retried"  "$(grep -e 'helm job runs\|cleared\|retry charts' $LOG | tr '\n' ,)" "helm job runs,cleared fleet.v2,retry charts,"
chk "28 order"                     "$(cat $T/trace)" "R12 R13 K34@cc1 R14 K35@cc1 R15 R16 "
chk "28 says so"                   "$(saw 'warning rancher left the helm release cattle-fleet-system/fleet.v2 pending')" "y"

# 29. the helm job keeps running: its release is left alone
cluster false n cc1=$k133
withrancher 2.11.19
touch $T/stuck ; echo 1000 > $T/helm-busy
k3s_upgrade_ladder nocommit >$T/out 2>&1 ; rc=$?
chk "29 rc"                        "$rc" "1"
chk "29 not cleared"               "$(saw 'cleared\|retry charts')" "n"

# 30. after each rancher step the images before it go, on every server, and no others
cluster true y cc1=$k133 cc2=$k133 cc3=$k133
withrancher 2.11.19
k3s_upgrade_ladder >$T/out 2>&1 ; rc=$?
chk "30 rc"                        "$rc" "0"
chk "30 one release at a time"     "$(grep '^rmi' $LOG | tr '\n' ,)" "rmi $RREPO:v2.11.19,rmi $RREPO:v2.12.17,rmi $RREPO:v2.13.13,rmi $RREPO:v2.14.9,rmi $RREPO:v2.15.5,"
chk "30 the running one stays"     "$(cat $T/images)" "$RREPO:v2.16.0"
chk "30 the other servers too"     "$(grep -c "remote cc[23] hex_sdk k3s_prune_images $RREPO:v2" $LOG)" "10"
chk "30 after the upgrade"         "$(grep -e '^rmi\|^helm upgrade' $LOG | head -2 | cut -d' ' -f1 | tr '\n' ' ')" "helm rmi "

# 31. an image that cannot be removed does not stop the climb
cluster false n cc1=$k133
withrancher 2.11.19
RMIFAIL=y
k3s_upgrade_ladder nocommit >$T/out 2>&1 ; rc=$?
chk "31 rc"                        "$rc" "0"
chk "31 order"                     "$(cat $T/trace)" "R12 R13 K34@cc1 R14 K35@cc1 R15 R16 "
chk "31 says so"                   "$(saw "warning k3s_upgrade_ladder: cc1 still has rancher images before $RREPO:v2.12.17")" "y"

# 32. a server rancher has moved away from gives up its old image too
cluster false n cc1=$k133
withrancher 2.11.19
k3s_prune_images $RREPO:v2.12.17 ; rc=$?
chk "32 rc"                        "$rc" "0"
chk "32 removed"                   "$(saw "^rmi $RREPO:v2.11.19$")$(cat $T/images)" "y"

# 33. a query that fails says nothing about what it asked for. The pods: a helm job may run,
#     so its pending release stays
cluster false n cc1=$k133
withrancher 2.11.19
touch $T/stuck ; PODSFAIL=y
k3s_upgrade_ladder nocommit >$T/out 2>&1 ; rc=$?
chk "33 pods rc"                   "$rc" "1"
chk "33 pods not cleared"          "$(saw 'cleared\|retry charts')" "n"
# The rancher release: not "no rancher", which would take k3s past what it supports
cluster true y cc1=$k133 cc2=$k133 cc3=$k133
withrancher 2.11.19
HELMFAIL=y
k3s_upgrade_ladder >$T/out 2>&1 ; rc=$?
chk "33 release rc"                "$rc" "1"
chk "33 release nothing moved"     "$(cat $T/trace)$(saw 'cubectl')" "n"
chk "33 release says why"          "$(saw 'error k3s_upgrade_ladder: cannot read the rancher release')" "y"
k3s_upgrade_ladder plan >$T/out 2>&1 ; rc=$?
chk "33 release plan rc"           "$rc" "1"
# A chart setting: not "no such chart"
cluster true y cc1=$k133 cc2=$k133 cc3=$k133
withrancher 2.11.19
SETTINGFAIL=y
k3s_upgrade_ladder >$T/out 2>&1 ; rc=$?
chk "33 setting rc"                "$rc" "1"
chk "33 setting stops there"       "$(cat $T/trace)" "R12 "
# The replicas: not one
cluster true y cc1=$k133 cc2=$k133 cc3=$k133
withrancher 2.11.19
REPLICASFAIL=y
k3s_upgrade_ladder >$T/out 2>&1 ; rc=$?
chk "33 replicas rc"               "$rc" "1"
chk "33 replicas nothing moved"    "$(cat $T/trace)" ""

# 34. the last rancher step timed out: a rerun waits for rancher there too, and then runs the
#     closing commits that run never got to
cluster true y cc1=$FINAL cc2=$FINAL cc3=$FINAL
withrancher 2.16.0
FLEETLAG=y
k3s_upgrade_ladder plan >$T/out 2>&1 ; rc=$?
chk "34 plan rc"                   "$rc" "0"
chk "34 plan says so"              "$(tail -1 $T/out)" "next: wait for rancher 2.16.0 to finish rolling out with its charts"
k3s_upgrade_ladder >$T/out 2>&1 ; rc=$?
chk "34 rc"                        "$rc" "1"
chk "34 says why"                  "$(saw 'error k3s_upgrade_ladder: rancher not settled on 2.16.0')" "y"
chk "34 no commit"                 "$(saw 'cubectl')" "n"
cluster true y cc1=$FINAL cc2=$FINAL cc3=$FINAL
withrancher 2.16.0
touch $T/stuck
k3s_upgrade_ladder plan >$T/out 2>&1
chk "34 plan clears nothing"       "$(saw 'cleared')" "n"
echo 1 > $T/helm-busy
k3s_upgrade_ladder >$T/out 2>&1 ; rc=$?
chk "34 settles rc"                "$rc" "0"
chk "34 cleared"                   "$(saw 'cleared fleet.v2')" "y"
chk "34 moves nothing"             "$(cat $T/trace)" ""
chk "34 commits"                   "$(tail -2 $LOG | tr '\n' ';')" "cubectl config commit k3s;cubectl config commit rancher --force;"
# A boot does not wait for it
cluster false n cc1=$FINAL
withrancher 2.16.0
FLEETLAG=y
k3s_upgrade_ladder nocommit >$T/out 2>&1 ; rc=$?
chk "34 boot rc"                   "$rc" "0"
chk "34 boot does not wait"        "$(outsaw 'waiting for rancher')" "n"

echo "pass=$pass fail=$fail"
[ $fail -eq 0 ]
