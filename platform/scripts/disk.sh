#!/bin/sh
# Keeps the volume of a disk formatted and mounted, inside a machine:
#
#   disk.sh check|apply NAME SERIAL MOUNT FILESYSTEM
#
# SERIAL is the serial number that the cloud gives the disk: lxd_NAME in LXD,
# and the ID of the volume in OpenStack. check exits with 3 when there is
# something to do. A volume that holds anything is never formatted.
set -eu
what=$1 name=$2 mount=$4 fs=$5
serial=$(printf %s "$3" | tr -cd 'A-Za-z0-9_')
short=$(printf %.20s "$3") # virtio keeps no more of it

die() {
	echo "disk $name: $*" >&2
	exit 1
}

# device: the block device of the disk
device() {
	for d in /sys/block/sd* /sys/block/vd*; do
		if [ -r "$d/device/vpd_pg80" ]; then
			[ "$(tr -cd 'A-Za-z0-9_' <"$d/device/vpd_pg80")" = "$serial" ] || continue
		elif [ -r "$d/serial" ]; then
			[ "$(cat "$d/serial")" = "$short" ] || continue
		else
			continue
		fi
		echo "/dev/${d##*/}"
		return
	done
}

# field NAME: a field of what blkid says of the device, such as TYPE
field() { blkid "$dev" | sed -n "s/.* $1=\"\([^\"]*\)\".*/\1/p"; }

# a disk added to a running machine takes a moment to appear
i=0
dev=$(device)
while [ -z "$dev" ]; do
	[ "$i" -lt 30 ] || die "no device with the serial number $3"
	i=$((i + 1))
	sleep 1
	dev=$(device)
done

have=$(field TYPE)
[ -z "$have" ] || [ "$have" = "$fs" ] || die "it holds $have, not $fs: nothing was changed"
mounted=$(awk -v m="$mount" '$2 == m { print $1 }' /proc/mounts | tail -n 1)
[ -z "$mounted" ] || [ "$mounted" = "$dev" ] || die "$mounted is mounted on $mount"

if [ -n "$have" ] && [ -n "$mounted" ] && grep -q "^UUID=$(field UUID) $mount $fs " /etc/fstab; then
	exit 0
fi
[ "$what" = apply ] || exit 3

if [ -z "$have" ]; then
	[ "$(head -c 1048576 "$dev" | tr -d '\000' | head -c 1 | wc -c)" -eq 0 ] || die "it holds data that is no known filesystem: nothing was changed"
	command -v "mkfs.$fs" >/dev/null || die "no mkfs.$fs in this machine"
	case $fs in
	ext4) mkfs.ext4 -q "$dev" >&2 ;;
	xfs) mkfs.xfs -q "$dev" >&2 ;;
	*) die "no file system $fs" ;;
	esac
fi
mkdir -p "$mount"
if [ -z "$mounted" ]; then
	[ -z "$(ls -A "$mount")" ] || die "$mount holds files, which the disk would hide"
fi
uuid=$(field UUID)
[ -n "$uuid" ] || die "no UUID after mkfs.$fs"
grep -q "^UUID=$uuid $mount " /etc/fstab || echo "UUID=$uuid $mount $fs defaults,nofail 0 2" >>/etc/fstab
[ -n "$mounted" ] || mount -t "$fs" "$dev" "$mount"
if command -v restorecon >/dev/null; then restorecon "$mount"; fi
if command -v systemctl >/dev/null; then systemctl daemon-reload; fi
