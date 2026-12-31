# HEX SDK

# PROG must be set before sourcing this file
if [ -z "$PROG" ] ; then
    echo "Error: PROG not set" >&2
    exit 1
fi

k3s_take_leader()
{
    source hex_tuning $SETTINGS_TXT cubesys.control.addrs
    if [ -z "$T_cubesys_control_addrs" ] ; then
        exit 0
    fi

    local eps=$(sed -e 's/,/:2379&/g' -e 's/$/:2379&/g' <<< $T_cubesys_control_addrs)

    export ETCDCTL_CACERT='/var/lib/rancher/k3s/server/tls/etcd/server-ca.crt'
    export ETCDCTL_CERT='/var/lib/rancher/k3s/server/tls/etcd/server-client.crt' 
    export ETCDCTL_KEY='/var/lib/rancher/k3s/server/tls/etcd/server-client.key'

    local member_id=$(etcdctl endpoint status -w json | jq '.[].Status.header.member_id' | xargs printf '%x')
    Quiet -n etcdctl --endpoints=$eps move-leader $member_id
}

k3s_reconfigure_mtu()
{
    # Delete dev flannel.1 and restart k3s 
    # so that flannel.1 can be recreated to honor new MTU
    Quiet -n ip link delete flannel.1
    Quiet -n systemctl restart k3s

    # Restart all pods on current node so that new pods will honor new MTU
    Quiet -n k3s kubectl delete pods -A --field-selector spec.nodeName=$HOSTNAME --force
}

# k3s upgrades one minor version at a time. The image ships the release it runs at
# K3S_FINAL_BIN and the releases between it and v1.26.6+k3s1, what every release before
# it shipped, at K3S_LADDER_DIR/<version>/k3s (core/k3s/Makefile, k3s.mk).
K3S_BIN=/usr/local/bin/k3s
K3S_FINAL_BIN=/opt/k3s/k3s
K3S_LADDER_DIR=/opt/k3s/ladder
# Read by cubectl's k3s commit (config_k3s.go) on the next migration boot. Under
# /var/lib/rancher/k3s, which CONFIG_MIGRATE carries to the new partition.
K3S_VERSION_FILE=/var/lib/rancher/k3s/cube-k3s-version
K3S_STEP_TIMEOUT=${K3S_STEP_TIMEOUT:-900}
K3S_STEP_POLL=${K3S_STEP_POLL:-10}

# v1.30.14+k3s2 -> 30
_k3s_minor()
{
    sed -nE 's/^v?1\.([0-9]+)\..*/\1/p' <<< "$1"
}

_k3s_bin_version()
{
    "$1" --version 2>/dev/null | awk 'NR==1{print $3}'
}

# The shipped release with the lowest minor above <minor>
_k3s_next_release()
{
    local minor=$1 v m best="" bestm=""
    for v in $(ls $K3S_LADDER_DIR 2>/dev/null) $(_k3s_bin_version $K3S_FINAL_BIN) ; do
        m=$(_k3s_minor $v)
        [ -n "$m" ] && [ "$m" -gt "$minor" ] || continue
        if [ -z "$bestm" ] || [ "$m" -lt "$bestm" ] ; then
            best=$v
            bestm=$m
        fi
    done
    echo $best
}

# Node <name> is Ready on <version>, the API server answers and every etcd member is
# healthy. Polls for up to K3S_STEP_TIMEOUT seconds.
_k3s_wait_settled()
{
    local node=$1 want=$2 waited=0
    while [ $waited -lt $K3S_STEP_TIMEOUT ] ; do
        if [ "$(k3s kubectl get node $node -o jsonpath='{.status.nodeInfo.kubeletVersion} {.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null)" = "$want True" ] &&
           k3s kubectl get --raw=/readyz >/dev/null 2>&1 &&
           ETCDCTL_CACERT=/var/lib/rancher/k3s/server/tls/etcd/server-ca.crt \
           ETCDCTL_CERT=/var/lib/rancher/k3s/server/tls/etcd/server-client.crt \
           ETCDCTL_KEY=/var/lib/rancher/k3s/server/tls/etcd/server-client.key \
               etcdctl endpoint health --cluster >/dev/null 2>&1 ; then
            return 0
        fi
        sleep $K3S_STEP_POLL
        waited=$((waited + K3S_STEP_POLL))
    done
    return 1
}

# Run this node's k3s at <version>, one of the releases the image ships, and record it in
# the node's git once the node is Ready on it.
k3s_step()
{
    local want=$1 bin self=$(hostname | tr '[:upper:]' '[:lower:]')
    if [ -x $K3S_LADDER_DIR/$want/k3s ] ; then
        bin=$K3S_LADDER_DIR/$want/k3s
    elif [ "$(_k3s_bin_version $K3S_FINAL_BIN)" = "$want" ] ; then
        bin=$K3S_FINAL_BIN
    else
        log_error "k3s_step: this image ships no k3s $want"
        return 1
    fi

    if [ "$(_k3s_bin_version $K3S_BIN)" != "$want" ] ; then
        cp -f $bin $K3S_BIN.new && mv -f $K3S_BIN.new $K3S_BIN || return 1
        # k3s.service waits for k3s without a limit; _k3s_wait_settled holds the deadline
        timeout ${K3S_STEP_TIMEOUT}s systemctl restart k3s
        if ! _k3s_wait_settled $self $want ; then
            log_error "k3s_step: $self not Ready on $want within ${K3S_STEP_TIMEOUT}s"
            return 1
        fi
    fi
    # Record the binary in the node's git, or the next fixpack's commit sweeps it in. A node
    # with no commit yet (a single node's migration boot) is skipped: its first commit takes
    # it in. A failure does not fail the step: the node already runs $want, and a rerun of
    # the ladder would not retry it, as the node is no longer behind.
    if git -C / log -1 >/dev/null 2>&1 ; then
        if ! $HEX_SDK git_push "k3s $want" >/dev/null ; then
            log_error "k3s_step: k3s $want not recorded in $self's git; record it with: hex_sdk git_push 'k3s $want'"
        fi
    fi
    echo $want > $K3S_VERSION_FILE
}

# Rancher moves one minor at a time too, through the charts the image ships at
# RANCHER_LADDER_DIR/<version>/rancher-<version>.tgz up to the one it runs in RANCHER_DATA_DIR
# (core/rancher/Makefile, rancher.mk). A chart's kubeVersion caps the Kubernetes it runs on:
# "< 1.38.0-0" for 2.16. It supports the three minors under the cap, 1.35 to 1.37, for k3s
# and for the clusters it manages alike.
RANCHER_DATA_DIR=/opt/rancher
RANCHER_LADDER_DIR=/opt/rancher/ladder
RANCHER_NS=cattle-system
RANCHER_STEP_TIMEOUT=${RANCHER_STEP_TIMEOUT:-1800}
K3S_KUBECONFIG=/etc/rancher/k3s/k3s.yaml
K3S_LADDER_LOCK=${K3S_LADDER_LOCK:-/run/lock/cube-upgrade-ladder}
# The fleet, webhook and turtles charts rancher deploys for itself, as rancher settings
# <name>-version name them. A release without the setting has no such chart.
RANCHER_MANAGED_CHARTS="fleet rancher-webhook rancher-turtles"

# 2.13.13 -> 13
_rancher_minor()
{
    sed -nE 's/^v?2\.([0-9]+)\..*/\1/p' <<< "$1"
}

_rancher_chart_version()
{
    tar xzOf "$1" rancher/Chart.yaml 2>/dev/null | awk '$1 == "version:" {print $2 ; exit}'
}

# The Kubernetes minor a rancher chart's kubeVersion caps it under, 38 for "< 1.38.0-0": of
# the chart at <tgz>, or of the deployed release with no argument, which helm keeps in its
# release secret (base64 of gzipped JSON, inside the secret's own base64).
_rancher_kube_cap()
{
    local kv
    if [ -n "${1:-}" ] ; then
        kv=$(tar xzOf "$1" rancher/Chart.yaml 2>/dev/null | sed -n 's/^kubeVersion: *//p')
    else
        kv=$(k3s kubectl -n $RANCHER_NS get secret -l owner=helm,name=rancher,status=deployed \
                 -o jsonpath='{.items[0].data.release}' 2>/dev/null |
             base64 -d 2>/dev/null | base64 -d 2>/dev/null | gunzip 2>/dev/null |
             jq -r '.chart.metadata.kubeVersion // empty' 2>/dev/null)
    fi
    sed -nE 's/^["'"'"' ]*< *v?1\.([0-9]+)\..*/\1/p' <<< "$kv"
}

_rancher_final_chart()
{
    ls $RANCHER_DATA_DIR/rancher-*.tgz 2>/dev/null | head -1
}

# The shipped chart of rancher 2.<minor>
_rancher_chart_for_minor()
{
    local c
    for c in $(_rancher_final_chart) $(ls $RANCHER_LADDER_DIR/*/rancher-*.tgz 2>/dev/null) ; do
        if [ "$(_rancher_minor $(_rancher_chart_version $c))" = "$1" ] ; then
            echo $c
            return 0
        fi
    done
    return 1
}

# The rancher release: "<version> <status>", e.g. "2.12.17 deployed"; nothing if none.
# Returns non-zero when helm cannot tell, which is not the same as none.
_rancher_deployed()
{
    local json
    json=$(helm --kubeconfig $K3S_KUBECONFIG list -n $RANCHER_NS -a -f '^rancher$' -o json 2>/dev/null) || return 1
    jq -r '.[0] // empty | (.chart | sub("^rancher-"; "")) + " " + .status' <<< "$json"
}

# The downstream clusters rancher would leave behind on a release that supports Kubernetes
# 1.<lo> and up: those on an older minor, and those not Ready, whose version is no proof
# (one Rancher cannot reach, or mid-upgrade). One "<name> (<id>) <version> Ready=<status>"
# per line. Returns 2 when rancher cannot list them.
_rancher_downstream_behind()
{
    local lo=$1 json
    json=$(k3s kubectl get clusters.management.cattle.io -o json 2>/dev/null) || return 2
    jq -r --argjson lo $lo '
        .items[] | select(.metadata.name != "local")
        | {id: .metadata.name, name: (.spec.displayName // .metadata.name),
           v: (.status.version.gitVersion // "unknown"),
           r: ([.status.conditions[]? | select(.type == "Ready") | .status][0] // "Unknown")}
        | select(.r != "True" or (((.v | capture("^v?1\\.(?<m>[0-9]+)\\.") | .m | tonumber)? // 0) < $lo))
        | "\(.name) (\(.id)) \(.v) Ready=\(.r)"' <<< "$json"
}

# Clear what a k3s restart leaves of a chart upgrade rancher was running: the helm release
# stays pending, and rancher passes over a pending release for good, without a word. Once no
# helm job of rancher's runs any more, drop the pending revision, which puts the release back
# on the one before, and touch the chart repo, which makes rancher deploy its charts again.
_rancher_clear_pending_charts()
{
    local names="$RANCHER_MANAGED_CHARTS fleet-crd" pending pods ns secret
    pending=$(k3s kubectl get secret -A -l "owner=helm,name in (${names// /,}),status in (pending-install,pending-upgrade,pending-rollback)" \
                  -o jsonpath='{range .items[*]}{.metadata.namespace} {.metadata.name}{"\n"}{end}' 2>/dev/null) || return 1
    [ -n "$pending" ] || return 0
    # Not piped into jq: jq 1.6 -e returns 0 on no input, so a failed query would read as no job
    pods=$(k3s kubectl -n $RANCHER_NS get pods -o json 2>/dev/null) || return 1
    jq -e '[.items[] | select(.metadata.name | startswith("helm-operation-"))
            | select(.status.phase == "Pending" or .status.phase == "Running")
            | select([.status.containerStatuses[]? | select(.name == "helm") | .state.terminated // empty] == [])
           ] == []' <<< "$pods" >/dev/null || return 1
    while read -r ns secret ; do
        log_warning "rancher left the helm release $ns/$secret pending with no job running, clearing it"
        k3s kubectl -n $ns delete secret $secret >/dev/null 2>&1 || return 1
    done <<< "$pending"
    k3s kubectl annotate --overwrite clusterrepos.catalog.cattle.io rancher-charts \
        cube.bigstack.co/charts-retried=$(date +%s) >/dev/null 2>&1
}

# Rancher <version> runs on every replica
_rancher_rolled_out()
{
    k3s kubectl -n $RANCHER_NS rollout status deploy/rancher --timeout=1s >/dev/null 2>&1 || return 1
    [ "$(k3s kubectl get setting server-version -o jsonpath='{.value}' 2>/dev/null)" = "v$1" ]
}

# Rancher has deployed the charts it manages for the release it runs: their helm releases
# carry the chart versions its settings name.
_rancher_charts_deployed()
{
    local releases name setting chart
    releases=$(helm --kubeconfig $K3S_KUBECONFIG list -A -o json 2>/dev/null) || return 1
    for name in $RANCHER_MANAGED_CHARTS ; do
        setting=$(k3s kubectl get setting $name-version --ignore-not-found -o json 2>/dev/null) || return 1
        chart=$(jq -r 'if (.value // "") != "" then .value else (.default // "") end' <<< "$setting") || return 1
        [ -n "$chart" ] || continue
        jq -e --arg n $name --arg c "$name-$chart" \
            'any(.[]; .name == $n and .chart == $c and .status == "deployed")' <<< "$releases" >/dev/null || return 1
    done
}

# Rancher <version> runs on every replica with the charts of that release, after clearing
# what would keep it from deploying them
_rancher_settled()
{
    _rancher_rolled_out $1 && _rancher_clear_pending_charts && _rancher_charts_deployed
}

# Rancher serves: its pods are up, and so is the webhook it puts in front of every secret,
# helm's release records included. After a boot a pod can still show the state it had before,
# so ask the webhook itself; a server-side dry run stores nothing.
_rancher_serving()
{
    k3s kubectl -n $RANCHER_NS rollout status deploy/rancher --timeout=1s >/dev/null 2>&1 || return 1
    k3s kubectl -n $RANCHER_NS create secret generic cube-ladder-probe --dry-run=server >/dev/null 2>&1
}

# Wait up to RANCHER_STEP_TIMEOUT for <check> [<args>] to pass
_rancher_wait()
{
    local waited=0
    while [ $waited -lt $RANCHER_STEP_TIMEOUT ] ; do
        "$@" && return 0
        sleep $K3S_STEP_POLL
        waited=$((waited + K3S_STEP_POLL))
    done
    return 1
}

# Upgrade the rancher release to the chart <tgz>, with the values cubectl's rancher commit
# gives it and the replicas it runs, and wait until it has settled on that release. The
# running one has to serve first: at a single node's migration boot k3s is ready well before
# rancher's pods are, and helm fails at once on the webhook.
rancher_step()
{
    local chart=$1 want replicas
    want=$(_rancher_chart_version $chart)
    [ -n "$want" ] || { log_error "rancher_step: no rancher chart at $chart" ; return 1 ; }
    if ! _rancher_wait _rancher_serving ; then
        log_error "rancher_step: the running rancher or its webhook does not answer after ${RANCHER_STEP_TIMEOUT}s"
        return 1
    fi
    replicas=$(k3s kubectl -n $RANCHER_NS get deploy rancher -o jsonpath='{.spec.replicas}' 2>/dev/null) ||
        { log_error "rancher_step: cannot read how many replicas rancher runs" ; return 1 ; }
    timeout 900 helm --kubeconfig $K3S_KUBECONFIG upgrade rancher $chart -n $RANCHER_NS \
        -f $RANCHER_DATA_DIR/chart-values.yaml --set replicas=${replicas:-1} >/dev/null || return 1
    # The chart surges a pod, and its required anti-affinity keeps that pod off every node
    # already running one: with as many replicas as nodes, or a single node, it never
    # schedules. Replace the pods one at a time instead.
    k3s kubectl -n $RANCHER_NS patch deploy/rancher --type=merge \
        -p '{"spec":{"strategy":{"rollingUpdate":{"maxSurge":0,"maxUnavailable":1}}}}' >/dev/null || return 1
    if ! _rancher_wait _rancher_settled $want ; then
        log_error "rancher_step: rancher not settled on $want within ${RANCHER_STEP_TIMEOUT}s"
        return 1
    fi
}

# Remove every other version of <image> (<repository>:<tag>) from this node's containerd
k3s_prune_images()
{
    local image=$1 old
    old=$(k3s crictl images -o json 2>/dev/null |
          jq -r --arg i "$image" --arg repo "${image%:*}:" \
              '.images[].repoTags[]? | select(startswith($repo) and . != $i)') || return 1
    [ -n "$old" ] || return 0
    k3s crictl --timeout 120s rmi $old >/dev/null
}

# Drop the rancher images before the one that runs now from the k3s servers <node>...: each
# takes 3 GB or more of the root filesystem, pulled and unpacked, and a climb that keeps them
# goes past the 85% where kubelet removes images by itself, close to the 90% where it evicts
# pods. The node's registry keeps those the image ships. Rancher has moved on by now, so a
# failure is only logged.
_rancher_prune_images()
{
    local image node self=$(hostname | tr '[:upper:]' '[:lower:]')
    image=$(k3s kubectl -n $RANCHER_NS get deploy rancher \
                -o jsonpath='{.spec.template.spec.containers[?(@.name=="rancher")].image}' 2>/dev/null)
    [ -n "$image" ] || return 0
    for node in "$@" ; do
        if [ "$node" = "$self" ] ; then
            k3s_prune_images $image
        else
            ( remote_run $node "$HEX_SDK k3s_prune_images $image" ) </dev/null
        fi || log_warning "k3s_upgrade_ladder: $node still has rancher images before $image"
    done
}

# Bring k3s and rancher up to the releases this image runs, each one minor at a time, and
# keep each inside the other's support: k3s steps up while the running rancher supports the
# next minor, and rancher steps up once its next release supports every k3s server. k3s
# goes one server at a time, so no two servers are ever more than one minor apart. A no-op
# once both run the image's releases. On HA it runs on the VIP holder, called when a roll
# completes (power_roll_advance); each server's migration boot has taken the first k3s step
# already, past what the old rancher supports, as the boot cannot wait for it. On a single
# node cubectl's k3s commit calls it with "nocommit" at the migration boot, and the boot goes
# on to what the closing commits would otherwise run here.
#
# Rancher leaves the clusters it manages to their owners: it steps up only while every one
# of them is Ready on a minor its next release supports, and otherwise holds where it is,
# names them and returns 0. Their owners upgrade them through the running rancher and
# carry on with "k3s upgrade_continue" (cli_k3s.cpp), which runs this again; "force" steps
# past them anyway, leaving them on a release rancher no longer supports. "plan" reports
# where it stands and what it would do next, and changes nothing.
#
# Stops at the first step that does not settle in time and returns non-zero. k3s and rancher
# are then still inside each other's support, and running it again carries on from there.
k3s_upgrade_ladder()
{
    is_control_node || return 0
    source hex_tuning $SETTINGS_TXT cubesys.ha
    if [ "$T_cubesys_ha" = "true" ] ; then
        source hex_tuning $SETTINGS_TXT cubesys.control.vip
        local vip=$T_cubesys_control_vip
        [ -n "$vip" ] || return 1
        if ! ip -o addr show | grep -qF " $vip/" ; then
            ( remote_run $vip "$HEX_SDK k3s_upgrade_ladder $*" )
            return $?
        fi
    fi

    mkdir -p $(dirname $K3S_LADDER_LOCK)
    case " $* " in
        *" plan "*)
            flock -n $K3S_LADDER_LOCK true || echo "a run is in progress"
            _k3s_upgrade_ladder_run "$@"
            return $?
            ;;
    esac
    (
        if ! flock -n 9 ; then
            log_error "k3s_upgrade_ladder: already running"
            echo "k3s_upgrade_ladder: already running" >&2
            exit 1
        fi
        _k3s_upgrade_ladder_run "$@"
    ) 9>$K3S_LADDER_LOCK
}

_k3s_ladder_say()
{
    log_info "k3s_upgrade_ladder: $*"
    echo "$*"
}

_k3s_ladder_fail()
{
    log_error "k3s_upgrade_ladder: $*"
    echo "$*" >&2
}

_k3s_upgrade_ladder_run()
{
    local nocommit=0 force=0 plan=0 a
    for a in "$@" ; do
        case "$a" in
            nocommit) nocommit=1 ;;
            force) force=1 ;;
            plan) plan=1 ;;
        esac
    done
    local final=$(_k3s_bin_version $K3S_FINAL_BIN)
    [ -n "$final" ] || { _k3s_ladder_fail "no k3s at $K3S_FINAL_BIN" ; return 1 ; }
    local rfinal_chart=$(_rancher_final_chart) rfinal="" rfinal_minor=""
    if [ -n "$rfinal_chart" ] ; then
        rfinal=$(_rancher_chart_version $rfinal_chart)
        rfinal_minor=$(_rancher_minor $rfinal)
    fi

    local self=$(hostname | tr '[:upper:]' '[:lower:]')
    local servers oldest newest target tm node ver stepped=0
    local deployed rver rstatus rminor rcap next nver ncap nlo nhi behind brc k3s_behind rancher_behind
    while : ; do
        servers=$(k3s kubectl get nodes -l node-role.kubernetes.io/control-plane -o json 2>/dev/null |
                  jq -r '.items[] | .metadata.name + " " + .status.nodeInfo.kubeletVersion')
        [ -n "$servers" ] || { _k3s_ladder_fail "cannot list the k3s servers" ; return 1 ; }
        oldest=$(awk '{split($2, v, "."); m = v[2] + 0; if (min == "" || m < min) min = m} END {print min}' <<< "$servers")
        newest=$(awk '{split($2, v, "."); m = v[2] + 0; if (m > max) max = m} END {print max}' <<< "$servers")
        k3s_behind=0
        awk -v f="$final" '$2 != f {behind=1} END {exit !behind}' <<< "$servers" && k3s_behind=1

        # No rancher release, or none shipped: k3s alone, as far as the image goes
        rancher_behind=0 rcap=""
        deployed=$(_rancher_deployed) || { _k3s_ladder_fail "cannot read the rancher release" ; return 1 ; }
        if [ -n "$deployed" ] && [ -n "$rfinal" ] ; then
            rver=${deployed% *} rstatus=${deployed#* }
            rminor=$(_rancher_minor $rver)
            if [ "$rstatus" != "deployed" ] ; then
                _k3s_ladder_fail "the rancher release $rver is $rstatus, not deployed; nothing moves until it is"
                return 1
            fi
            # A patch release on the same minor is the rancher commit's (config_rancher.go)
            [ "${rminor:-0}" -ge "$rfinal_minor" ] || rancher_behind=1
            rcap=$(_rancher_kube_cap)
            [ -n "$rcap" ] || rcap=$(_rancher_kube_cap $(_rancher_chart_for_minor $rminor))
            [ -n "$rcap" ] || { _k3s_ladder_fail "cannot tell which Kubernetes rancher $rver supports" ; return 1 ; }
        fi

        if [ $plan -eq 1 ] ; then
            echo "k3s servers: $(awk '{printf "%s%s %s", sep, $1, $2 ; sep=", "}' <<< "$servers"); this image runs $final"
            [ -z "$deployed" ] || echo "rancher: $rver; this image runs ${rfinal:-none}"
        fi

        if [ $k3s_behind -eq 1 ] && { [ -z "$rcap" ] || [ $((oldest + 1)) -lt "$rcap" ] ; } ; then
            target=$(_k3s_next_release $oldest)
            tm=$(_k3s_minor $target)
            if [ "$tm" != "$((oldest + 1))" ] ; then
                _k3s_ladder_fail "the image ships no v1.$((oldest + 1)) to step up from v1.$oldest"
                return 1
            fi
            if [ $plan -eq 1 ] ; then
                echo "next: k3s $target"
                return 0
            fi
            for node in $(awk -v t=$tm '{split($2, v, "."); if (v[2] + 0 < t) print $1}' <<< "$servers") ; do
                ver=$(awk -v n=$node '$1 == n {print $2}' <<< "$servers")
                _k3s_ladder_say "$node $ver -> $target"
                if [ "$node" = "$self" ] ; then
                    k3s_step $target
                else
                    ( remote_run $node "$HEX_SDK k3s_step $target" ) </dev/null
                fi || { _k3s_ladder_fail "k3s_step $target failed on $node" ; return 1 ; }
                if ! _k3s_wait_settled $node $target ; then
                    _k3s_ladder_fail "$node not settled on $target within ${K3S_STEP_TIMEOUT}s"
                    return 1
                fi
                stepped=1
            done
            continue
        fi

        if [ $rancher_behind -eq 1 ] ; then
            if ! next=$(_rancher_chart_for_minor $((rminor + 1))) ; then
                _k3s_ladder_fail "the image ships no rancher 2.$((rminor + 1)) to step up from $rver"
                return 1
            fi
            nver=$(_rancher_chart_version $next)
            ncap=$(_rancher_kube_cap $next)
            [ -n "$ncap" ] || { _k3s_ladder_fail "no kubeVersion in $next" ; return 1 ; }
            nlo=$((ncap - 3)) nhi=$((ncap - 1))
            if [ "$oldest" -lt "$nlo" ] || [ "$newest" -gt "$nhi" ] ; then
                _k3s_ladder_fail "rancher $nver supports k3s v1.$nlo to v1.$nhi, and the servers run v1.$oldest to v1.$newest"
                return 1
            fi
            behind=$(_rancher_downstream_behind $nlo) ; brc=$?
            [ $brc -ne 2 ] || behind="(rancher cannot list its downstream clusters)"
            if [ -n "$behind" ] ; then
                if [ $force -eq 1 ] ; then
                    while read -r ver ; do
                        log_warning "k3s_upgrade_ladder: forced past downstream cluster $ver"
                        echo "forced past: $ver"
                    done <<< "$behind"
                else
                    if [ $plan -eq 1 ] ; then
                        echo "next: rancher $nver, once these downstream clusters run Kubernetes v1.$nlo or later and are Ready:"
                    else
                        log_warning "k3s_upgrade_ladder: rancher holds at $rver: downstream clusters below v1.$nlo or not Ready: $(tr '\n' ';' <<< "$behind")"
                        echo "rancher holds at $rver. These downstream clusters must run Kubernetes v1.$nlo or later and be Ready first:"
                    fi
                    sed 's/^/  /' <<< "$behind"
                    echo "Upgrade them through rancher $rver, then run 'k3s upgrade_continue';"
                    echo "'k3s upgrade_continue force' goes on without them, onto a rancher that no longer supports them."
                    return 0
                fi
            fi
            if [ $plan -eq 1 ] ; then
                echo "next: rancher $nver"
                return 0
            fi
            _k3s_ladder_say "rancher $rver -> $nver"
            rancher_step $next || { _k3s_ladder_fail "rancher_step $nver failed" ; return 1 ; }
            _rancher_prune_images $(awk '{print $1}' <<< "$servers")
            stepped=1
            continue
        fi

        if [ $k3s_behind -eq 1 ] ; then
            _k3s_ladder_fail "k3s $final needs a newer rancher than $rver, and this image ships none"
            return 1
        fi
        break
    done

    # A run that timed out in the last rancher step leaves the release on its final version,
    # so nothing above is behind any more: wait here until rancher has settled on it, and run
    # the closing commits that run never got to. Not at a boot, which cannot wait for it.
    if [ -n "$rcap" ] && [ $plan -eq 1 ] ; then
        if ! _rancher_rolled_out $rver || ! _rancher_charts_deployed ; then
            echo "next: wait for rancher $rver to finish rolling out with its charts"
            return 0
        fi
    elif [ -n "$rcap" ] && [ $nocommit -eq 0 ] && ! _rancher_settled $rver ; then
        _k3s_ladder_say "waiting for rancher $rver to settle"
        if ! _rancher_wait _rancher_settled $rver ; then
            _k3s_ladder_fail "rancher not settled on $rver within ${RANCHER_STEP_TIMEOUT}s"
            return 1
        fi
        stepped=1
    fi

    if [ $plan -eq 1 ] ; then
        echo "nothing to do"
        return 0
    fi
    [ $stepped -eq 1 ] || return 0
    _k3s_ladder_say "every k3s server runs $final${rfinal:+, rancher runs $rfinal}"
    [ $nocommit -eq 0 ] || return 0
    cubectl config commit k3s
    [ -z "$deployed" ] || cubectl config commit rancher --force
}

# Carry on with k3s_upgrade_ladder in the background, where it held or stopped: a step takes
# minutes. "force" takes it past the downstream clusters that held it. For the CLI's
# k3s upgrade_continue; k3s upgrade_status (k3s_upgrade_ladder plan) shows where it stands,
# and the unit's journal what the run did.
k3s_upgrade_continue()
{
    local force=
    [ "${1:-}" != "force" ] || force=force
    if systemctl is-active -q cube-upgrade-ladder ; then
        echo "A run started on this node is still going: 'k3s upgrade_status' shows where it stands." >&2
        return 1
    fi
    systemd-run --unit=cube-upgrade-ladder --collect --quiet $HEX_SDK k3s_upgrade_ladder $force || return 1
    echo "Started. 'k3s upgrade_status' shows where it stands; journalctl -u cube-upgrade-ladder what it did."
}
