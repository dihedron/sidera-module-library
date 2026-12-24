# check: the policy $1 is the text in POLICY. The token is in BAO_TOKEN.
B() { BAO_ADDR=https://127.0.0.1:${PORT:-8200} BAO_CACERT=/opt/openbao/tls/ca.crt bao "$@"; }

check() {
	[ "$(B policy read "$1" 2>/dev/null)" = "$(printf '%s' "$POLICY")" ]
}

apply() {
	printf '%s\n' "$POLICY" | B policy write "$1" - >/dev/null
}
