#!/bin/bash
#
# Unit test for migrate_octavia_ca_critical in ../modules/sdk_migrate.sh, and for the
# CA core/octavia/certs/create_certificates.sh makes from octavia-certs.cnf. A CA with
# a non-critical basicConstraints is refused by python 3.13's strict verification
# (openssl verify -x509_strict refuses it the same way); the migration re-signs it in
# place with the same key, subject, serial and subject key identifier, so a client
# cert signed by the old CA still verifies. Needs openssl 3 (x509 -ext); no cluster.
#   Run: bash test_migrate_octavia_ca_critical.sh
#
D="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
T=$(mktemp -d); trap 'rm -rf $T' EXIT
sed -n "/^migrate_octavia_ca_critical()/,/^}/p" $D/../modules/sdk_migrate.sh |
    sed -e "s|/etc/octavia/certs|$T/certs|" -e "s|/etc/octavia/octavia.conf|$T/octavia.conf|" > $T/fn.sh
source $T/fn.sh
FAILS=0
check() { if [ "$2" = "$3" ] ; then echo "ok   $1" ; else echo "FAIL $1: got $2 want $3" ; FAILS=$((FAILS+1)) ; fi ; }
log_info() { :; }; log_warning() { echo "$*" >> $T/warn; }
systemctl() { echo "$*" >> $T/restart; }
PASS='Cube0s!'
printf '[certificates]\nca_private_key_passphrase = %s\n' "$PASS" > $T/octavia.conf

# a CA the way the old octavia-certs.cnf made it (basicConstraints not critical), and a
# client cert it signed, with the authority key identifier octavia-certs.cnf asks for
oldca() {
    rm -rf $T/certs $T/warn $T/restart; mkdir -p $T/certs/private; cd $T/certs || exit 1
    openssl genrsa -passout pass:$PASS -des3 -out private/cakey.pem 2048 2>/dev/null
    openssl req -x509 -new -key private/cakey.pem -passin pass:$PASS -subj "/O=Bigstack Ltd/CN=bigstack.co" \
        -days 3650 -addext "basicConstraints=CA:true" -addext "subjectKeyIdentifier=hash" -out ca_01.pem 2>/dev/null
    openssl req -newkey rsa:2048 -nodes -keyout client.key -subj "/O=Bigstack Ltd/CN=client" -out client.csr 2>/dev/null
    printf 'basicConstraints=CA:FALSE\nsubjectKeyIdentifier=hash\nauthorityKeyIdentifier=keyid,issuer\n' > ext
    openssl x509 -req -in client.csr -CA ca_01.pem -CAkey private/cakey.pem -passin pass:$PASS -CAcreateserial \
        -days 3650 -extfile ext -out client-.pem 2>/dev/null
    cat client-.pem client.key > client.pem
    cd - >/dev/null || exit 1
}
crit() { [ -f $1 ] || { echo missing; return; }; openssl x509 -in $1 -noout -text | grep -q 'Basic Constraints: critical' && echo y || echo n; }
strict() { openssl verify -x509_strict -CAfile $1 $2 >/dev/null 2>&1 && echo ok || echo refused; }
caid() { openssl x509 -in $1 -noout -serial -subject -pubkey -ext subjectKeyIdentifier | md5sum | cut -c1-32; }

oldca
check "the old CA is not critical" "$(crit $T/certs/ca_01.pem)" "n"
check "strict verification refuses the old CA" "$(strict $T/certs/ca_01.pem $T/certs/client.pem)" "refused"
before=$(caid $T/certs/ca_01.pem)
migrate_octavia_ca_critical; rc=$?
check "re-sign: rc" "$rc" "0"
check "re-sign: CA is critical" "$(crit $T/certs/ca_01.pem)" "y"
check "re-sign: same serial, subject, key and SKI" "$(caid $T/certs/ca_01.pem)" "$before"
check "re-sign: the old client cert verifies strictly" "$(strict $T/certs/ca_01.pem $T/certs/client.pem)" "ok"
check "re-sign: old CA kept" "$(crit $T/certs/ca_01.pem.noncritical)" "n"
check "re-sign: octavia units restarted" "$(cat $T/restart)" "try-restart octavia-api octavia-worker octavia-health-manager octavia-housekeeping"
rm -f $T/restart; m=$(md5sum < $T/certs/ca_01.pem)
migrate_octavia_ca_critical; rc=$?
check "second run: rc" "$rc" "0"
check "second run: CA untouched" "$(md5sum < $T/certs/ca_01.pem)" "$m"
check "second run: no restart" "$(cat $T/restart 2>/dev/null)" ""

oldca; m=$(md5sum < $T/certs/ca_01.pem)
printf '[certificates]\nca_private_key_passphrase = wrong\n' > $T/octavia.conf
migrate_octavia_ca_critical; rc=$?
check "wrong passphrase: rc" "$rc" "1"
check "wrong passphrase: CA untouched" "$(md5sum < $T/certs/ca_01.pem)" "$m"
check "wrong passphrase: warned, no restart" "$([ -s $T/warn ] && echo y)$(cat $T/restart 2>/dev/null)" "y"
printf '[certificates]\nca_private_key_passphrase = %s\n' "$PASS" > $T/octavia.conf

# a client cert some other CA signed: re-signing cannot make it verify, so keep the CA
oldca; m=$(md5sum < $T/certs/ca_01.pem)
openssl req -x509 -newkey rsa:2048 -nodes -keyout $T/other.key -subj "/CN=other" -days 1 \
    -addext "basicConstraints=critical,CA:true" -out $T/other.pem 2>/dev/null
openssl x509 -req -in $T/certs/client.csr -CA $T/other.pem -CAkey $T/other.key -CAcreateserial \
    -days 1 -out $T/certs/client.pem 2>/dev/null
migrate_octavia_ca_critical; rc=$?
check "foreign client cert: rc" "$rc" "1"
check "foreign client cert: CA untouched" "$(md5sum < $T/certs/ca_01.pem)" "$m"
check "foreign client cert: warned, no restart" "$([ -s $T/warn ] && echo y)$(cat $T/restart 2>/dev/null)" "y"

rm -rf $T/certs $T/restart
migrate_octavia_ca_critical; rc=$?
check "no certs: rc, nothing done" "$rc$(cat $T/restart 2>/dev/null)" "0"

# a new cluster: the CA create_certificates.sh makes from octavia-certs.cnf
mkdir -p $T/new && ( cd $T/new && bash $D/../../octavia/certs/create_certificates.sh $T/new/certs/ $D/../../octavia/certs/octavia-certs.cnf ) >/dev/null 2>&1
check "new CA is critical" "$(crit $T/new/certs/ca_01.pem)" "y"
check "new client cert verifies strictly" "$(strict $T/new/certs/ca_01.pem $T/new/certs/client.pem)" "ok"

[ $FAILS -eq 0 ] && echo "PASS" || { echo "$FAILS FAILED"; exit 1; }
