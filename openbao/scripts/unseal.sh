# check: the local server is unsealed. apply: give it the key shares in
# KEY_1 ... KEY_$1 until it is; they go through the API on stdin, never in
# a command line.
B() { BAO_ADDR=https://127.0.0.1:${PORT:-8200} BAO_CACERT=/opt/openbao/tls/ca.crt bao "$@"; }

check() {
	B status >/dev/null 2>&1
}

apply() {
	i=1
	while [ "$i" -le "$1" ]; do
		eval "k=\${KEY_$i}"
		# shellcheck disable=SC2154 # set by the eval
		printf '{"key": "%s"}' "$k" | curl -fsS --cacert /opt/openbao/tls/ca.crt -X PUT --data-binary @- \
			"https://127.0.0.1:${PORT:-8200}/v1/sys/unseal" >/dev/null
		if check; then
			return 0
		fi
		i=$((i + 1))
	done
}
