# installed.sh: the release of Kafka that /opt/kafka points to, or nothing
[ ! -d /opt/kafka/bin ] || { cd -P /opt/kafka && pwd | sed 's/.*-//'; }
