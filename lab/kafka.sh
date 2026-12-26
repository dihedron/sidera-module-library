# Run as kafka on a member: "send SERVER TOPIC" makes the topic, and writes a
# record with each compression; "read SERVER TOPIC" prints those of the topic, sorted; and
# "strangers ADDRESS" fails if the server lets in who has no certificate.
export LOG_DIR=/var/lib/kafka
c=/etc/kafka/client.properties
case $1 in
send)
	/opt/kafka/bin/kafka-topics.sh --bootstrap-server "$2" --command-config "$c" --create --if-not-exists --topic "$3" --partitions 6 >&2
	for z in none gzip snappy lz4 zstd; do
		echo "$z é 中" | /opt/kafka/bin/kafka-console-producer.sh --bootstrap-server "$2" --command-config "$c" --topic "$3" \
			--compression-codec "$z" --request-required-acks all >&2
	done
	;;
read)
	/opt/kafka/bin/kafka-console-consumer.sh --bootstrap-server "$2" --command-config "$c" --topic "$3" --from-beginning \
		--timeout-ms 8000 2>/dev/null | LC_ALL=C sort -u
	;;
strangers)
	printf 'security.protocol=SSL\nssl.truststore.type=PEM\nssl.truststore.location=/etc/kafka/tls/ca.crt\ndefault.api.timeout.ms=6000\nrequest.timeout.ms=5000\n' >/var/lib/kafka/stranger.properties
	! /opt/kafka/bin/kafka-topics.sh --bootstrap-server "$2" --command-config /var/lib/kafka/stranger.properties --list >/dev/null 2>&1
	;;
esac
