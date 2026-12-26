# Prints the state of the cluster, asked of the server $1: the replication of
# its controllers, the brokers that serve, and the partitions with a replica
# that lags.
export LOG_DIR=/var/lib/kafka
c=/etc/kafka/client.properties
/opt/kafka/bin/kafka-metadata-quorum.sh --bootstrap-server "$1" --command-config "$c" describe --replication | awk 'NF >= 7 && $1 ~ /^[0-9]+$/ { print "controller", $1, $NF, $(NF - 1) }'
/opt/kafka/bin/kafka-cluster.sh list-endpoints --bootstrap-server "$1" --command-config "$c" | awk '$1 ~ /^[0-9]+$/ { print "broker", $1 }'
/opt/kafka/bin/kafka-topics.sh --bootstrap-server "$1" --command-config "$c" --describe --under-replicated-partitions | awk '/Partition:/ { print "lagging", $2 "-" $4 }'
