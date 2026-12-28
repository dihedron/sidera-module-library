#!/bin/sh
# Lets the login user become root and starts sshd: run by cloud-init in a new
# machine.
#
#   access.sh USER sudo|doas
set -eu
user=$1
mkdir -p /etc/sudoers.d /etc/doas.d
case $2 in
sudo)
	echo "$user ALL=(ALL) NOPASSWD: ALL" >/etc/sudoers.d/90-sidera
	chmod 0440 /etc/sudoers.d/90-sidera
	;;
doas)
	# Debian reads doas.conf, Alpine doas.d too
	f=/etc/doas.conf
	if [ -e /etc/alpine-release ]; then f=/etc/doas.d/90-sidera.conf; fi
	echo "permit nopass $user as root" >>"$f"
	chmod 0400 "$f"
	;;
esac
if command -v systemctl >/dev/null; then
	systemctl enable --now ssh || systemctl enable --now sshd
else
	rc-update add sshd default
	rc-service sshd restart
fi
