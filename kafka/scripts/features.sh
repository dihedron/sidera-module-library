# features.sh: lets the cluster use what the release $2 brought. $1 is a server.

export LOG_DIR=/var/lib/kafka
features() { /opt/kafka/bin/kafka-features.sh --bootstrap-server "$1" --command-config /etc/kafka/client.properties "$2" ${3:+--release-version "$3"}; }

# check: whether the metadata are at the newest version that the members know
check() { features "$1" describe | awk '$2 == "metadata.version" { ok = $6 == $8 } END { exit !ok }'; }

# apply: raises them; there is no way back
apply() { features "$1" upgrade "$2" >&2; }
