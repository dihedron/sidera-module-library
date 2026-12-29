# Copies /home and /var as one tree, with the new volumes mounted inside it.
# Arguments: VOLUME=MOUNT-POINT.

for s in rsyslog cron crond chronyd unattended-upgrades packagekit dnf-makecache.timer; do systemctl stop "$s" 2>/dev/null || :; done
journalctl --relinquish-var
root=$(mktemp -d /run/cis.XXXXXX)
for arg; do
	mkdir -p "$root${arg#*=}"
	mount "/dev/cis/${arg%%=*}" "$root${arg#*=}"
done
# with their labels, where SELinux keeps some
selinux=
[ ! -d /sys/fs/selinux ] || selinux=--selinux
code=0
# shellcheck disable=SC2086 # one word or none
tar -C / --one-file-system --acls $selinux --xattrs -cf - home var | tar -C "$root" --acls $selinux --xattrs --numeric-owner -xpf - || code=$?
chmod 0700 "$root/var/log/audit"
sync
umount -R "$root/var" "$root/home"
rmdir "$root/var" "$root/home" "$root"
[ "$code" = 0 ]
