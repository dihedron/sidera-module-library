# id.sh have: the ID of the cluster whose storage the host has, or nothing.
# id.sh new: 16 random bytes in hexadecimal, to make one of.
case $1 in
have)
	meta=/var/lib/kafka/data/meta.properties
	[ ! -f "$meta" ] || sed -n 's/^cluster\.id=//p' "$meta"
	;;
new) od -An -N16 -tx1 /dev/urandom ;;
esac
