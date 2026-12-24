# check: a $1 (secrets or auth) of type $3 is enabled at the path $2. The
# token is in BAO_TOKEN.
B() { BAO_ADDR=https://127.0.0.1:${PORT:-8200} BAO_CACERT=/opt/openbao/tls/ca.crt bao "$@"; }

check() {
	B "$1" list -format=json | grep -q "\"$2/\": {"
}

apply() {
	B "$1" enable -path="$2" "$3" >/dev/null
}
