# disk.sh DIR IMAGE: gives DIR a file system that can seal programs (ext4 with
# fs-verity). If that of the host is none, it is one in the file IMAGE.

check() {
	[ -d "$1" ] || return 1
	[ "$(findmnt -n -o FSTYPE -T "$1")" = ext4 ] || return 1
	tune2fs -l "$(findmnt -n -v -o SOURCE -T "$1")" 2>/dev/null | grep '^Filesystem features:' | grep -qw verity
}

apply() {
	mkdir -p "$1"
	check "$@" && return
	# what is there would be hidden, and no policy would find it any more
	[ -z "$(ls -A "$1")" ] || sr_fail "$1 is not empty, and its file system has no fs-verity: move the files away" precondition
	if [ ! -e "$2" ]; then
		truncate -s 256M "$2.new"
		# a small disk would get blocks of 1 KiB, which fs-verity does not take
		mkfs.ext4 -q -b 4096 -O verity "$2.new"
		mv "$2.new" "$2"
	fi
	grep -q "^$2 " /etc/fstab || echo "$2 $1 ext4 loop,nodev,nosuid 0 2" >>/etc/fstab
	systemctl daemon-reload
	mount "$1"
	if sr_have restorecon; then restorecon -R "$1"; fi
}
