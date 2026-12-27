# pem.sh: the key of the host and its certificate in one file, as Kafka wants
# them. The directory $1 has server.key; $2 is the certificate.

# check: whether server.pem has the two, as they are now
check() { [ -s "$1/server.key" ] && [ "$(cat "$1/server.key" && printf '%s\n' "$2")" = "$(cat "$1/server.pem" 2>/dev/null)" ]; }

# apply: writes it; only root and the group kafka read it at any time
apply() {
	umask 077
	{ cat "$1/server.key" && printf '%s\n' "$2"; } >"$1/server.pem.new"
	chown root:kafka "$1/server.pem.new"
	chmod 0640 "$1/server.pem.new"
	mv "$1/server.pem.new" "$1/server.pem"
}
