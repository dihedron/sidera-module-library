# check: the topic $2 exists, for the server $1. apply: create it with $3
# partitions, each on $4 hosts.
topics() {
	server=$1
	shift
	LOG_DIR=/var/lib/kafka /opt/kafka/bin/kafka-topics.sh --bootstrap-server "$server" --command-config /etc/kafka/client.properties "$@"
}

check() {
	topics "$1" --list | grep -qxF "$2"
}

apply() {
	topics "$1" --create --if-not-exists --topic "$2" --partitions "$3" --replication-factor "$4" >&2
}
