# remove.sh: no table of ours, and nothing that loads it

check() {
	[ ! -e /etc/systemd/system/sidera-firewall.service ] && [ ! -e /etc/sidera-firewall.nft ] || return 1
	! sr_have nft || ! nft list table inet sidera >/dev/null 2>&1
}

apply() {
	unit=/etc/systemd/system/sidera-firewall.service
	[ ! -e "$unit" ] || systemctl disable --now sidera-firewall.service
	rm -f -- "$unit" /etc/sidera-firewall.nft
	systemctl daemon-reload
	! nft list table inet sidera >/dev/null 2>&1 || nft delete table inet sidera
}
