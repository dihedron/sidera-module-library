# remove.sh: no table of ours, and nothing that loads it

check() {
	[ ! -e /etc/systemd/system/sidera-firewall.service ] && [ ! -e /etc/sidera-firewall.nft ] && [ ! -e /etc/sidera-firewall.next ] || return 1
	! sr_have nft || ! nft list table inet sidera >/dev/null 2>&1
}

apply() {
	unit=/etc/systemd/system/sidera-firewall.service
	systemctl stop sidera-firewall-undo.timer 2>/dev/null || true
	[ ! -e "$unit" ] || systemctl disable --now sidera-firewall.service
	rm -f -- "$unit" /etc/sidera-firewall.nft /etc/sidera-firewall.next
	systemctl daemon-reload
	! nft list table inet sidera >/dev/null 2>&1 || nft delete table inet sidera
}
