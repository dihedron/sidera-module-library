# releases.sh: the directories in /opt with a release of Kafka
for d in /opt/kafka_*-*; do
	[ ! -x "$d/bin/kafka-server-start.sh" ] || echo "$d"
done
