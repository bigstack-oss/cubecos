#!/bin/bash
#
# Unit test for alert_jail_run() in ../modules/sdk_alert.sh: runs of one exec response at the same
# time do not share a Kubernetes object.
#
# cube-cos-api runs up to four responses at once. The Job and the ConfigMap were named after the
# script only, so of several alerts for one script most runs failed at `kubectl apply` and could
# delete the Job of the one that ran.
#
# Pure bash and jq with a stubbed kubectl. Developer-run, like the other sdk_sh/tests.
#   Run: bash test_alert_jail_run.sh   (exit 0 = pass)

set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
T=$(mktemp -d) ; trap 'rm -rf "$T"' EXIT
FAIL=0
ck() { if [ "$1" == "$2" ] ; then echo "ok - $3" ; else echo "FAIL - $3: got '$1', want '$2'" ; FAIL=1 ; fi ; }

PROG=test
. "$HERE/../modules/sdk_alert.sh"

ALERT_RESP_DIR=$T/resp ALERT_SHARE_DIR=$T/share KUBECTL=kubectl_stub
mkdir -p $T/k8s $ALERT_RESP_DIR $ALERT_SHARE_DIR/exec_job_templates
MakeTempDir() { mktemp -d "$T/job.XXXXXX" ; }
RemoveTempFiles() { : ; }
sleep() { command sleep 0.05 ; }
# the templates are given as JSON, so yq has nothing to convert
yq() { cat ; }
for t in shell bin ; do
    echo '{"metadata":{"name":""},"spec":{"template":{"spec":{"volumes":[{"configMap":{"name":""}}],"containers":[{"command":["/bin/bash",""],"env":[{"name":"EVENT","value":""}]}]}}}}' \
        > $ALERT_SHARE_DIR/exec_job_templates/exec_${t}_job.yaml.in
done

# an object is a file; making one that exists fails, as kubectl create and a changed Job's apply do
kubectl_stub()
{
    case "$1 $2" in
        "get namespace") return 0 ;;
        "create configmap") ( set -C ; : > "$T/k8s/cm-$3" ) 2>/dev/null || { echo "$3 exists" >> $T/errors ; return 1 ; } ;;
        "delete configmap") rm "$T/k8s/cm-$3" 2>/dev/null || echo "no $3" >> $T/errors ;;
        "apply -f")
            local job=$(jq -r .metadata.name "$3") cm=$(jq -r '.spec.template.spec.volumes[0].configMap.name' "$3")
            [ -e "$T/k8s/cm-$cm" ] || echo "$job: no ConfigMap $cm" >> $T/errors
            ( set -C ; : > "$T/k8s/job-$job" ) 2>/dev/null || { echo "$job exists" >> $T/errors ; return 1 ; }
            echo "$job" >> $T/names
            jq -r '.spec.template.spec.containers[0].env[0].value' "$3" >> $T/ran ;;
        "get job") command sleep 0.3 ; [ -e "$T/k8s/job-$3" ] && echo True ;;
        "delete job") rm "$T/k8s/job-$3" 2>/dev/null || echo "no $3" >> $T/errors ;;
    esac
}

long=$(printf 'restart-the-service-%.0s' 1 2 3 4)
for t in shell bin ; do
    : > $T/names ; : > $T/ran ; : > $T/errors
    for n in 1 2 3 4 ; do alert_jail_run "$long" $t "event $n" >/dev/null & done
    wait
    ck "$(sort $T/ran | tr '\n' ',')" "event 1,event 2,event 3,event 4," "$t: every event ran, with its own data"
    ck "$(cat $T/errors)" "" "$t: no run met another's Job or ConfigMap"
    ck "$(ls $T/k8s)" "" "$t: nothing is left behind"
    ck "$(awk 'length > 63' $T/names)" "" "$t: a long script name still makes a valid Job name"
done

exit $FAIL
