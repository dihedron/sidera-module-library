# identity.sh: the key and the certificate by which the SPIRE Server shows LXD
# who it is, in the directory $1, for the user $2, with the name $3

# check: whether they are there; those that are there are never replaced
check() { [ -s "$1/client.crt" ] && [ -s "$1/client.key" ]; }

# apply: makes them. LXD trusts the certificate itself, not who signed it, and the
# SPIRE plugin refuses a key that others can read
apply() {
	umask 077
	openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 3650 \
		-subj "/CN=$3" \
		-addext "keyUsage=critical,digitalSignature" -addext "extendedKeyUsage=clientAuth" \
		-keyout "$1/client.key.new" -out "$1/client.crt.new"
	chown "$2:$2" "$1/client.key.new" "$1/client.crt.new"
	chmod 0400 "$1/client.key.new"
	chmod 0444 "$1/client.crt.new"
	mv "$1/client.key.new" "$1/client.key"
	mv "$1/client.crt.new" "$1/client.crt"
}
