#!/bin/bash
#
# Unit test for fqdn_cert_files in ../modules/sdk_fqdn.sh (#2572).
#
# cluster > fqdn > certificate lists /var/support for the certificate, the private key and the
# CA certificate. That directory also holds snapshots, reports and the map files of running hex
# programs, which used to fill the list and shift its numbers between the prompts. Only text files
# with a PEM certificate, or an unencrypted PEM private key, are listed now.
#
# Self-contained: extracts only the function under test.  Run: bash test_fqdn_cert_files.sh
# (exit 0 = pass)
#
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="${SDK_FQDN_SRC:-$DIR/../modules/sdk_fqdn.sh}"
export LC_ALL=C

for f in _fqdn_err fqdn_cert_files ; do
    fn="$(awk -v n="$f" '$0 == n "()" {f=1} f{print} f&&/^}/{exit}' "$SRC")"
    [ -n "$fn" ] || { echo "FAIL: $f not found in $SRC" ; exit 1 ; }
    eval "$fn"
done

pass=0 fail=0
chk() { if [ "$2" = "$3" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $1: got [$2] want [$3]"; fi; }

T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
S=$T/support
mkdir -p "$S"

cert() { printf -- '-----BEGIN CERTIFICATE-----\nMIIB\n-----END CERTIFICATE-----\n' ; }
key() { printf -- '-----BEGIN %sPRIVATE KEY-----\nMIIE\n-----END %sPRIVATE KEY-----\n' "$1" "$1" ; }
# an encrypted key in the traditional format: the RSA/EC header stays, a Proc-Type line marks it
enc_key() { printf -- '-----BEGIN %sPRIVATE KEY-----\nProc-Type: 4,ENCRYPTED\nDEK-Info: AES-256-CBC,0123456789ABCDEF0123456789ABCDEF\n\nMIIE\n-----END %sPRIVATE KEY-----\n' "$1" "$1" ; }

# what the install reads
cert > "$S/leaf.pem"
{ cert ; cert ; } > "$S/chain.crt"
cert > "$S/SERVER.CER"
cert > "$S/server"                                   # no extension
cert > "$S/my cert.pem"
{ printf 'Bag Attributes\n    localKeyID: 01\nsubject=CN = cos.example.test\n' ; cert ; } > "$S/from-pfx.pem"
key "" > "$S/server.key"
key "RSA " > "$S/rsa.key"
key "EC " > "$S/ec.key"
{ cert ; key "" ; } > "$S/both.pem"

# what it cannot read, or what is not a certificate at all
key "ENCRYPTED " > "$S/encrypted.key"
enc_key "RSA " > "$S/legacy-rsa-enc.key"
enc_key "EC " > "$S/legacy-ec-enc.key"
{ cert ; enc_key "RSA " ; } > "$S/both-enc.pem"     # its certificate is still readable
printf '\x30\x82\x01\x0a\x02\x82\x01\x01\x00\xc0' > "$S/der.cer"
{ printf 'PK\003\004\024\000\000\000' ; cert ; } > "$S/CUBE_3.3.0_unconfigured.snapshot"
{ printf 'leaf.pem\000\000\000\000\n' ; cert ; } > "$S/certs.tar"
printf '00400000-00452000 r-xp 00000000 fd:00 1234 /usr/sbin/hex_cli\n' > "$S/map_hex_cli.4321"
printf '{"ready": true}\n' > "$S/set-ready.json"
printf -- '-----BEGIN CERTIFICATE REQUEST-----\nMIIC\n-----END CERTIFICATE REQUEST-----\n' > "$S/server.csr"
printf 'see -----BEGIN CERTIFICATE----- below\n' > "$S/notes.txt"
{ head -c 70000 /dev/zero | tr '\0' 'a' ; printf '\n' ; cert ; } > "$S/late.pem"   # past the head
mkdir "$S/dir.pem" ; cert > "$S/dir.pem/inner.pem"
ln -s "$S/leaf.pem" "$S/link.pem"

lines() { tr '\n' ' ' | sed 's/ $//' ; }

OUT=$(fqdn_cert_files "$S" certificate) ; RC=$?
chk "certificate rc" "$RC" 0
chk "certificate list" "$(lines <<< "$OUT")" "SERVER.CER both-enc.pem both.pem chain.crt from-pfx.pem leaf.pem link.pem my cert.pem server"

OUT=$(fqdn_cert_files "$S" key) ; RC=$?
chk "key rc" "$RC" 0
chk "key list" "$(lines <<< "$OUT")" "both.pem ec.key rsa.key server.key"

# the same answer however often it is asked: nothing it lists comes and goes with other programs
A=$(fqdn_cert_files "$S" certificate) ; printf 'x\n' > "$S/map_hex_config.999"
B=$(fqdn_cert_files "$S" certificate) ; rm -f "$S/map_hex_config.999"
chk "a map file appearing changes nothing" "$B" "$A"

E=$T/empty ; mkdir "$E"
chk "empty dir lists nothing" "$(fqdn_cert_files "$E" certificate)" ""
fqdn_cert_files "$E" key >/dev/null ; chk "empty dir rc" "$?" 0
chk "missing dir lists nothing" "$(fqdn_cert_files "$T/none" certificate)" ""

ERR=$(fqdn_cert_files "$S" ca 2>&1 >/dev/null) ; RC=$?
chk "unknown kind rc" "$RC" 1
chk "unknown kind named" "$(grep -c "not 'ca'" <<< "$ERR")" 1

echo "pass=$pass fail=$fail"
[ $fail -eq 0 ]
