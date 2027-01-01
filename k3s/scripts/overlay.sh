# overlay.sh ADDRESS...: fails unless each address answers. They are those that other
# nodes have in the network of the pods, so the way there is through its UDP port.
PATH=$PATH:/var/lib/rancher/k3s/data/current/bin
silent=
for a; do
	ping -c 1 -W 2 "$a" >/dev/null 2>&1 || silent="$silent $a"
done
[ -z "$silent" ] || {
	echo "no answer from$silent" >&2
	exit 1
}
