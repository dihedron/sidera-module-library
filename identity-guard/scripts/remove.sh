# remove.sh DIR IMAGE: deletes the configuration and the programs, and takes away the
# file system that disk.sh made for them

check() { [ ! -e /etc/identity-guard ] && [ ! -e /var/lib/identity-guard ] && [ ! -e "$1" ] && [ ! -e "$2" ]; }

apply() {
	if [ -e "$2" ]; then
		if mountpoint -q "$1"; then umount "$1"; fi
		sed -i "\\#^$2 #d" /etc/fstab
		systemctl daemon-reload
		rm -f -- "$2"
	fi
	rm -rf -- "${1:?}" /etc/identity-guard /var/lib/identity-guard /var/cache/identity-guard
}
