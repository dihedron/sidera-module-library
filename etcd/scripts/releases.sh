# releases.sh: the directory of each release of etcd on the host
for d in /opt/etcd-v[0-9]*; do
	[ ! -d "$d" ] || printf '%s\n' "$d"
done
