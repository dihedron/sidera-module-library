# killall.sh: ends the containers that k3s left, as they go on without it, and takes
# their mounts, network and firewall rules away. The service is stopped. The data stay.
bin=/var/lib/rancher/k3s/data/current/bin

# the processes of k3s's own containerd, which each hold a container
shims() {
	for p in /proc/[0-9]*; do
		case $(readlink "$p/exe" 2>/dev/null) in
		/var/lib/rancher/k3s/data/*) echo "${p#/proc/}" ;;
		esac
	done
}

mounts() {
	awk '$2 ~ "^/run/k3s/" || $2 ~ "^/var/lib/kubelet/" || $2 ~ "^/run/netns/cni-" { print $2 }' /proc/mounts | sort -r
}

check() {
	[ -z "$(shims)" ] && [ -z "$(mounts)" ] && [ ! -e /sys/class/net/cni0 ]
}

# others: from what iptables-save prints, writes how to take the chains of Kubernetes,
# flannel and the network plugins away. The rules of others stay.
others() {
	awk '
		function ours(c) { return c ~ /^(KUBE-|CNI-|FLANNEL-)/ }
		/^\*/ { print; jumps = flush = gone = ""; next }
		/^:/ { c = substr($1, 2); if (ours(c)) { flush = flush "-F " c "\n"; gone = gone "-X " c "\n" }; next }
		/^-A / {
			if (ours($2)) next
			for (i = 3; i < NF; i++) if ($i == "-j" && ours($(i + 1))) { sub(/^-A/, "-D"); jumps = jumps $0 "\n"; break }
			next
		}
		/^COMMIT/ { printf "%s%s%s", jumps, flush, gone; print }
	'
}

apply() {
	# the containers, all at once, then what held them
	for g in /sys/fs/cgroup/kubepods.slice /sys/fs/cgroup/kubepods; do
		[ ! -e "$g/cgroup.kill" ] || echo 1 >"$g/cgroup.kill"
	done
	for p in $(shims); do
		kill -9 "$p" 2>/dev/null || true
	done
	# an end takes a moment, and a mount is busy until then
	for _ in 1 2 3 4 5 6 7 8 9 10; do
		mounts | while IFS= read -r m; do
			umount "$m" 2>/dev/null || true
		done
		[ -n "$(mounts)$(shims)" ] || break
		sleep 1
	done
	for n in /run/netns/cni-*; do
		[ ! -f "$n" ] || rm -f "$n"
	done
	for l in cni0 flannel.1 flannel-wg; do
		[ ! -e "/sys/class/net/$l" ] || ip link delete "$l"
	done
	if [ -x "$bin/aux/iptables-nft-save" ]; then
		# the tools of k3s, which wrote them
		PATH=$bin/aux:$PATH
		iptables-nft-save 2>/dev/null | others | iptables-nft-restore --noflush || true
		iptables-legacy-save 2>/dev/null | others | iptables-legacy-restore --noflush || true
		ip6tables-nft-save 2>/dev/null | others | ip6tables-nft-restore --noflush || true
		ip6tables-legacy-save 2>/dev/null | others | ip6tables-legacy-restore --noflush || true
	fi
	# the addresses that the containers had
	rm -rf /var/lib/cni/networks /var/lib/cni/results
}
