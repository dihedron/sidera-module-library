# load.sh VERSION: the rules of /etc/sidera-firewall.next, now and at each start

check() {
	[ -f /etc/sidera-firewall.nft ] || return 1
	[ "$(cat /etc/sidera-firewall.nft)" = "$(cat /etc/sidera-firewall.next)" ] || return 1
	[ -f /etc/systemd/system/sidera-firewall.service ] || return 1
	[ "$(systemctl show -p NeedDaemonReload sidera-firewall.service)" = NeedDaemonReload=no ] || return 1
	systemctl is-enabled sidera-firewall.service >/dev/null 2>&1 || return 1
	systemctl is-active sidera-firewall.service >/dev/null || return 1
	! systemctl is-active sidera-firewall-undo.timer >/dev/null || return 1
	nft list chain inet sidera "version_$1" >/dev/null 2>&1
}

apply() {
	# from here on, going back leads to the new rules
	sr_write_atomic /etc/sidera-firewall.nft 0644 </etc/sidera-firewall.next
	systemctl daemon-reload
	systemctl enable sidera-firewall.service
	systemctl restart sidera-firewall.service
	systemctl stop sidera-firewall-undo.timer 2>/dev/null || true
}
