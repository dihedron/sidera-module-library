# timezone.sh ZONE: the clock of the host shows ZONE, now and after a restart
zones=/usr/share/zoneinfo

check() {
	[ -L /etc/localtime ] || return 1
	link=$(sr_readlink /etc/localtime)
	[ "${link##*/zoneinfo/}" = "$1" ] && [ -f /etc/localtime ] || return 1
	[ ! -f /etc/timezone ] || [ "$(cat /etc/timezone)" = "$1" ]
}

apply() {
	if [ ! -f "$zones/$1" ]; then
		[ -d "$zones" ] || sr_fail "there are no time zones on this host: install the package tzdata" precondition
		sr_fail "there is no time zone $1 on this host: an old name may be in the package tzdata-legacy" invalid_argument
	fi
	[ ! -d /etc/localtime ] || sr_fail "/etc/localtime is a directory" precondition
	new=/etc/.localtime.sidera
	rm -f -- "$new"
	ln -s "$zones/$1" "$new"
	mv -f -- "$new" /etc/localtime
	! sr_have restorecon || restorecon /etc/localtime # the label of the link, not of the zone
	[ ! -f /etc/timezone ] || printf '%s\n' "$1" | sr_write_atomic /etc/timezone 0644
}
