# look.sh WIREGUARD: what the module has to know of a host, as lines of KEY VALUE.
# It prints no secret: of the settings of k3s only those that it asks for.
etc=/etc/rancher/k3s data=/var/lib/rancher/k3s
kernel=$(uname -r)

echo "clock $(date +%s)"
if [ -f "$etc/sidera" ]; then
	echo "cluster $(cat "$etc/sidera")"
else
	for f in /usr/local/bin/k3s /usr/bin/k3s "$data/server" "$etc/config.yaml" /etc/systemd/system/k3s.service /etc/systemd/system/k3s-agent.service /etc/init.d/k3s /etc/init.d/k3s-agent; do
		[ ! -e "$f" ] || echo "foreign $f"
	done
fi
if [ -x /usr/local/bin/k3s ]; then
	/usr/local/bin/k3s --version 2>/dev/null | sed -n 's/^k3s version v\([^ ]*\).*/version \1/p'
elif [ -f "$etc/version" ]; then
	# of the data that uninstall left
	echo "version $(cat "$etc/version")"
fi
[ ! -f "$data/server/tls/server-ca.crt" ] || echo "server yes"
[ ! -f "$data/agent/client-kubelet.crt" ] || echo "joined yes"
[ ! -d "$data/server/db/etcd" ] || echo "etcd yes"
for f in "$data"/agent/images/k3s-airgap-images-*; do
	[ ! -f "$f" ] || echo "images yes"
done
if [ -f "$etc/config.yaml" ]; then
	sed -n -e 's/^ *"\(server\|cluster-cidr\|service-cidr\)": "\([^"]*\)".*/\1_was \2/p' -e 's/^ *"cluster-init": true.*/founder yes/p' "$etc/config.yaml"
fi

# the interface of the default route, for a host that the fleet knows by another address
awk '$2 == "00000000" { print "interface " $1; exit }' /proc/net/route
# what listens on a port that k3s needs: 6443, 10250, 2379 and 2380
for f in /proc/net/tcp /proc/net/tcp6; do
	[ ! -r "$f" ] || awk '$4 == "0A" { sub(/.*:/, "", $2); print $2 }' "$f"
done | sort -u | sed -n -e 's/^192B$/port 6443/p' -e 's/^280A$/port 10250/p' -e 's/^094B$/port 2379/p' -e 's/^094C$/port 2380/p'
[ ! -e /sys/fs/selinux/enforce ] || echo "selinux yes"

# A module may be in a file or a part of the kernel. None at all: the kernel was
# updated and the host has not started since, as Alpine keeps no old ones.
missing=
for m in overlay br_netfilter xt_comment "$([ "$1" = yes ] && echo wireguard || echo vxlan)"; do
	cat "/lib/modules/$kernel/modules.dep" "/lib/modules/$kernel/modules.builtin" 2>/dev/null | sed 's/:.*//' | grep -q "/$m\.ko" || missing="$missing $m"
done
if [ -n "$missing" ]; then
	echo "missing$missing"
	echo "kernel $kernel"
	# Enterprise Linux 10 has some of them in a package, which is there for newer
	# kernels only when the host has not started for a while
	if command -v dnf >/dev/null && [ -n "$(dnf -q repoquery "kernel-modules-extra-$kernel" 2>/dev/null)" ]; then
		echo "extra yes"
	fi
fi
