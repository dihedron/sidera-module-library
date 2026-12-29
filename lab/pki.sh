#!/bin/sh
# Makes the lab's CA, and a certificate and key for each machine, into DIR:
# ca.crt, NAME.crt and NAME.key, the certificate naming NAME, ADDRESS,
# 127.0.0.1 and id.modules.lab, the name of Keycloak's cluster. Kept when they exist; down removes them with the lab.
#
#   pki.sh DIR NAME=ADDRESS...
set -eu

dir="$1"
shift
mkdir -p "$dir"
chmod 700 "$dir"
cd "$dir"
if [ ! -f ca.key ]; then
	openssl genpkey -quiet -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out ca.key
	openssl req -x509 -new -key ca.key -sha256 -days 30 -subj "/CN=sidera-modules-lab CA" \
		-addext "keyUsage = critical, keyCertSign, cRLSign" -out ca.crt # Python 3.13 and later want keyUsage
fi
for pair in "$@"; do
	name="${pair%%=*}" address="${pair#*=}"
	[ -f "$name.crt" ] && continue
	openssl genpkey -quiet -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out "$name.key"
	openssl req -new -key "$name.key" -subj "/CN=$name" -out "$name.csr"
	printf 'subjectAltName = DNS:%s, DNS:id.modules.lab, IP:%s, IP:127.0.0.1\nextendedKeyUsage = serverAuth, clientAuth\n' "$name" "$address" >"$name.ext"
	openssl x509 -req -in "$name.csr" -CA ca.crt -CAkey ca.key -CAcreateserial -sha256 -days 30 -extfile "$name.ext" -out "$name.crt" 2>/dev/null
	rm "$name.csr" "$name.ext"
done
chmod 600 ./*.key
