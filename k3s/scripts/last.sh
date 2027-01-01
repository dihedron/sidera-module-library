# last.sh: the newest snapshot of etcd on this server, or nothing. The names end with
# the time it was taken, in seconds since 1970.
last=0 name=
for f in /var/lib/rancher/k3s/server/db/snapshots/*; do
	t=${f##*-}
	t=${t%.zip}
	case $t in
	'' | *[!0-9]*) continue ;;
	esac
	[ "$t" -le "$last" ] || last=$t name=${f##*/}
done
[ -z "$name" ] || echo "$name"
