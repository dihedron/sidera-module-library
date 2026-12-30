# loaded.sh VERSION: "yes" if the host has these rules loaded, and to stay
if sr_have nft && ! systemctl is-active sidera-firewall-undo.timer >/dev/null &&
	nft list chain inet sidera "version_$1" >/dev/null 2>&1; then
	echo yes
fi
