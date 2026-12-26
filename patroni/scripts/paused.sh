# Succeeds when the member has read that automatic failover is paused: Patroni
# keeps its settings in the data directory $1, where they outlive etcd.
grep -Eq '"pause": *true' "$1/patroni.dynamic.json"
