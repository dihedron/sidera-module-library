# check: the storage is formatted for the cluster $1. apply: format it, once: a
# storage of another cluster is refused, never formatted again.
meta=/var/lib/kafka/data/meta.properties

check() {
	[ -f "$meta" ] && grep -qxF "cluster.id=$1" "$meta"
}

apply() {
	if [ -f "$meta" ]; then
		echo "/var/lib/kafka/data belongs to another cluster: $(grep '^cluster.id=' "$meta"), not $1" >&2
		return 1
	fi
	LOG_DIR=/var/lib/kafka /opt/kafka/bin/kafka-storage.sh format --cluster-id "$1" --config /etc/kafka/server.properties >&2
}
