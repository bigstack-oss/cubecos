#!/bin/bash
#
# Unit test for the Rancher part of an FQDN switch in ../modules/sdk_fqdn.sh (#2568).
#
# Rancher's downstream clusters registered on the control VIP with the appliance's CA, and
# their agents can only be told about a new address or CA through the address they already
# have. So a switch, a reset or a certificate replacement must not touch what they rely on:
# the ingress' default certificate (tls-private), the CA Rancher hands out (tls-ca), its
# server-url, or the running Rancher. Browsers get the operator's certificate from an ingress
# for the FQDN alone, which repeats the rules of the charts' host-less ones.
#
# Self-contained: extracts only the functions under test and stubs kubectl, terraform and
# curl, so it needs no cluster.  Run: bash test_fqdn_rancher_downstream.sh   (exit 0 = pass)
#
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="${SDK_FQDN_SRC:-$DIR/../modules/sdk_fqdn.sh}"
command -v jq >/dev/null || { echo "SKIP: jq not found" ; exit 0 ; }

for f in _fqdn_err _fqdn_step _fqdn_tf _fqdn_k8s_secret_apply _fqdn_rancher_deployed \
         _fqdn_ingress_copy fqdn_ingress_apply _fqdn_cluster_certs fqdn_cluster_apply ; do
    fn="$(awk -v n="$f" '$0 == n "()" {f=1} f{print} f&&/^}/{exit}' "$SRC")"
    [ -n "$fn" ] || { echo "FAIL: $f not found in $SRC" ; [ "$f" = _fqdn_ingress_copy ] || [ "$f" = fqdn_ingress_apply ] || exit 1 ; }
    eval "$fn"
done

pass=0 fail=0
chk() { if [ "$2" = "$3" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $1: got [$2] want [$3]"; fi; }

# ---- fixture ----------------------------------------------------------------
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
VIP=10.0.0.100 FQDN="" RANCHER=1
FQDN_CERT_DIR=$T/cube FQDN_INGRESS_PORT=10443 FQDN_INGRESS_SECRET=fqdn-tls
FQDN_KEYCLOAK_METADATA=$T/idp.xml FQDN_FEDERATION_DIR=$T/fed
TERRAFORM_VAR_FILE_KEYCLOAK_ADMIN_PASSWORD=$T/pw.tfvars
mkdir -p "$T/cube" "$T/www" "$T/fed"
echo operator > "$T/cube/server.cert" ; echo opkey > "$T/cube/server.key" ; echo opca > "$T/cube/ca.cert"
echo appliance > "$T/www/server.cert" ; echo apkey > "$T/www/server.key"

fqdn_get() { echo -n "$FQDN" ; }
shared_ip() { echo -n "$VIP" ; }
public_host() { echo -n "${FQDN:-$VIP}" ; }
public_cert_dir() { [ -n "$FQDN" ] && echo -n "$T/cube" || echo -n "$T/www" ; }
is_control_node() { true ; }
_fqdn_keycloak_on() { true ; }
cubectl() { true ; }
cmd() { true ; }
Quiet() { "$@" ; }

ingress_json() {
    cat <<JSON
{"apiVersion":"networking.k8s.io/v1","kind":"Ingress",
 "metadata":{"name":"$2","namespace":"$1","uid":"u1","resourceVersion":"7",
   "annotations":{"meta.helm.sh/release-name":"$2","field.cattle.io/publicEndpoints":"[]",
                  "nginx.ingress.kubernetes.io/proxy-read-timeout":"1800"}},
 "spec":{"ingressClassName":"nginx","rules":[{"http":{"paths":[{"path":"$3","pathType":"Prefix",
   "backend":{"service":{"name":"$2-svc","port":{"number":80}}}}]}}]},
 "status":{"loadBalancer":{}}}
JSON
}

# kubectl: reads come from the fixture, everything that changes the cluster is logged, and
# what is applied is kept under $T/applied
k3s_stub() {
    local ns="" a=("$@")
    if [ "$1" = -n ] ; then ns=$2 ; a=("${@:3}") ; fi
    case "${a[0]} ${a[1]:-}" in
        "get deployment") [ $RANCHER = 1 ] ;;
        "get ingress") case "$ns/${a[2]}" in
                           keycloak/keycloak-keycloakx) ingress_json "$ns" "${a[2]}" /auth ;;
                           cattle-system/rancher) ingress_json "$ns" "${a[2]}" / ;;
                           *) return 1 ;;
                       esac ;;
        "get secret") return 1 ;;
        "create secret") echo "secret $ns/${a[3]} ${a[*]:4}" ;;   # --dry-run=client -o yaml
        "replace -f") local s ; s=$(cat) ; echo "replace ${s%% --dry-run*}" | sed "s#$T/##g" >> "$T/log" ;;
        "apply -f") local j n ; j=$(cat) ; [ -n "$j" ] || return 1    # "no objects passed to apply"
                    n=$(jq -r '.metadata.namespace' <<< "$j")
                    echo "$j" > "$T/applied.$n" ; echo "apply $n/$(jq -r .metadata.name <<< "$j")" >> "$T/log" ;;
        *) echo "$ns ${a[*]}" >> "$T/log" ;;
    esac
}
FQDN_K3S=k3s_stub
terraform_stub() {
    [ "$1" = state ] && { echo '{"resources":[{"type":"rancher2_bootstrap","instances":[{"attributes":{"token":"t"}}]}]}' ; return ; }
    local m v=""
    for m in "$@" ; do case "$m" in -target=*) v+=" ${m#-target=module.}" ;; *=*) [[ $m = -var-file* ]] || v+=" $m" ;; esac ; done
    echo "terraform$v" >> "$T/log"
}
TERRAFORM_CUBE=terraform_stub
curl_stub() { echo "curl $*" >> "$T/log" ; }
CURL=curl_stub
OPENSTACK=true
CEPH=false      # no ceph in this fixture: the dashboard steps are skipped

run() { : > "$T/log" ; rm -f "$T"/applied.* ; OUT=$(fqdn_cluster_apply "$@" 2>&1) ; RC=$? ; }
seen() { grep -cE "$1" "$T/log" ; }
untouched() {
    chk "$1: default ingress certificate untouched" "$(seen 'tls-private')" 0
    chk "$1: Rancher's CA untouched" "$(seen 'tls-ca')" 0
    chk "$1: server-url untouched" "$(seen 'server-url')" 0
    chk "$1: Rancher not restarted" "$(seen 'rollout')" 0
}
host_of() { jq -r '.spec.rules[0].host' "$T/applied.$1" 2>/dev/null ; }

# 1. set, with Rancher
echo '<x entityID="https://cos.example.test:5443/v3/mellon/metadata">' > "$T/fed/v3.xml"
FQDN=cos.example.test RANCHER=1
run
chk "set rc" "$RC" 0
untouched set
chk "set: operator's certificate for the FQDN" \
    "$(grep -c 'replace secret keycloak/fqdn-tls --cert=cube/server.cert --key=cube/server.key' "$T/log")" 1
chk "set: keycloak on the FQDN" "$(host_of keycloak)" cos.example.test
chk "set: rancher on the FQDN" "$(host_of cattle-system)" cos.example.test
chk "set: keycloak carries the certificate" "$(jq -c .spec.tls "$T/applied.keycloak" 2>/dev/null)" \
    '[{"hosts":["cos.example.test"],"secretName":"fqdn-tls"}]'
chk "set: rancher names no secret it lacks" "$(jq -c .spec.tls "$T/applied.cattle-system" 2>/dev/null)" null
chk "set: the chart's paths and backend" \
    "$(jq -c '[.spec.rules[0].http.paths[0] | .path, .backend.service.name]' "$T/applied.cattle-system" 2>/dev/null)" '["/","rancher-svc"]'
chk "set: the chart's timeouts, not its ownership" "$(jq -c .metadata.annotations "$T/applied.cattle-system" 2>/dev/null)" \
    '{"nginx.ingress.kubernetes.io/proxy-read-timeout":"1800"}'
chk "set: no status or uid copied" "$(jq -c '[.status, .metadata.uid, .metadata.resourceVersion]' "$T/applied.cattle-system" 2>/dev/null)" '[null,null,null]'
chk "set: Rancher signs on at the FQDN, its provider stays on the VIP" \
    "$(grep -c '^terraform rancher cube_controller=10.0.0.100 public_host=cos.example.test$' "$T/log")" 1
chk "set: its Keycloak client is on the FQDN" "$(grep -c '^terraform keycloak_rancher cube_controller=cos.example.test$' "$T/log")" 1

# 2. the certificate replaced while the FQDN stays
run cert
chk "cert rc" "$RC" 0
untouched cert
chk "cert: the FQDN's secret refreshed" "$(seen 'replace secret keycloak/fqdn-tls')" 1
chk "cert: no terraform" "$(seen '^terraform')" 0

# 3. set on a cluster without Rancher
RANCHER=0
run
chk "no rancher rc" "$RC" 0
untouched "no rancher"
chk "no rancher: keycloak on the FQDN" "$(host_of keycloak)" cos.example.test
chk "no rancher: nothing in cattle-system" "$(seen 'cattle-system')" 0
chk "no rancher: no rancher terraform" "$(seen 'rancher')" 0

# 4. reset
echo '<x entityID="https://10.0.0.100:5443/v3/mellon/metadata">' > "$T/fed/v3.xml"
FQDN="" RANCHER=1
run
chk "reset rc" "$RC" 0
untouched reset
chk "reset: nothing applied" "$(seen '^apply|^replace')" 0
chk "reset: the FQDN's ingresses and secret removed" \
    "$(seen '^cattle-system delete ingress fqdn --ignore-not-found$|^keycloak delete ingress/fqdn secret/fqdn-tls --ignore-not-found$')" 2
chk "reset: Rancher signs on at the VIP" "$(grep -c '^terraform rancher cube_controller=10.0.0.100 public_host=10.0.0.100$' "$T/log")" 1

# 5. a failed ingress is reported, not swallowed
FQDN=cos.example.test
echo '<x entityID="https://cos.example.test:5443/v3/mellon/metadata">' > "$T/fed/v3.xml"
ingress_json() { return 1 ; }
run
chk "failure rc" "$RC" 1
chk "failure named" "$(grep -c 'failed: certificates' <<< "$OUT")" 1

echo "pass=$pass fail=$fail"
[ $fail -eq 0 ]
