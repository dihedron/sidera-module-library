# check: the local server is unsealed. apply: give it the key shares in
# KEY_1 ... KEY_$1 until it has the threshold of them; they go through the
# API on stdin, never in a command line. A member that joins the cluster
# unseals a moment later, once it has caught up: apply waits for it.
B() { BAO_ADDR=https://127.0.0.1:${PORT:-8200} BAO_CACERT=/opt/openbao/tls/ca.crt bao "$@"; }

check() {
	B status >/dev/null 2>&1
}

apply() {
	i=1
	while [ "$i" -le "$1" ]; do
		eval "k=\${KEY_$i}"
		# shellcheck disable=SC2154 # set by the eval
		r="$(printf '{"key": "%s"}' "$k" | curl -fsS --cacert /opt/openbao/tls/ca.crt -X PUT --data-binary @- \
			"https://127.0.0.1:${PORT:-8200}/v1/sys/unseal")"
		# the progress starts again from 0 once the threshold is reached
		case "$r" in *'"sealed":false'* | *'"progress":0,'*) break ;; esac
		i=$((i + 1))
	done
	n=0
	while [ "$n" -lt 60 ]; do
		check && return 0
		sleep 1
		n=$((n + 1))
	done
	echo "still sealed after the key shares: fewer than the threshold?" >&2
	return 1
}
