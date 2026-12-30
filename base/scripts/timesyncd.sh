# timesyncd.sh SERVER...: systemd-timesyncd asks these servers, and no others of its files
file=/etc/systemd/timesyncd.conf.d/sidera.conf

# The empty line drops the servers of the files before this one. The built-in ones are
# asked only by a host that has no others.
wanted() { printf '# sidera: base/base.star\n[Time]\nNTP=\nNTP=%s\n' "$*"; }

check() {
	[ -f "$file" ] && [ "$(cat "$file")" = "$(wanted "$@")" ] || return 1
	systemctl is-enabled systemd-timesyncd.service >/dev/null 2>&1 && systemctl is-active systemd-timesyncd.service >/dev/null
}

apply() {
	old=
	[ ! -f "$file" ] || old=$(cat "$file")
	mkdir -p "${file%/*}"
	wanted "$@" | sr_write_atomic "$file" 0644
	systemctl enable systemd-timesyncd.service >&2
	systemctl restart systemd-timesyncd.service
	tries=0
	while [ "$tries" -lt 30 ]; do
		sleep 1
		tries=$((tries + 1))
		[ -z "$(timedatectl show-timesync --value -p NTPMessage 2>/dev/null)" ] || return 0
	done
	if [ -n "$old" ]; then
		printf '%s\n' "$old" | sr_write_atomic "$file" 0644
	else
		rm -f -- "$file"
	fi
	systemctl restart systemd-timesyncd.service
	sr_fail "no time server answered in 30 seconds, so the host has its old ones again: $*" unavailable
}
