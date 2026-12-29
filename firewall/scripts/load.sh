# load.sh VERSION: the rules of /etc/sidera-firewall.nft, now and at each start

check() {
	[ -f /etc/systemd/system/sidera-firewall.service ] || return 1
	[ "$(systemctl show -p NeedDaemonReload sidera-firewall.service)" = NeedDaemonReload=no ] || return 1
	systemctl is-enabled sidera-firewall.service >/dev/null 2>&1 || return 1
	systemctl is-active sidera-firewall.service >/dev/null || return 1
	nft list chain inet sidera "version_$1" >/dev/null 2>&1
}

apply() {
	systemctl daemon-reload
	systemctl enable sidera-firewall.service
	systemctl restart sidera-firewall.service
}
