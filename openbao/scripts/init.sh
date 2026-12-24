# check: the cluster is initialized. apply: initialize it with $1 key shares
# and a threshold of $2, the shares encrypted for the PGP keys in the files
# $4 (comma-separated) and the root token for the one in $5, the result in
# the file $3. Nothing in it is in the clear.
B() { BAO_ADDR=https://127.0.0.1:${PORT:-8200} BAO_CACERT=/opt/openbao/tls/ca.crt bao "$@"; }

check() {
	B status -format=json 2>/dev/null | grep -q '"initialized": *true'
}

apply() {
	umask 077
	B operator init -key-shares="$1" -key-threshold="$2" -pgp-keys="$4" -root-token-pgp-key="$5" -format=json >"$3.new"
	mv "$3.new" "$3"
}
