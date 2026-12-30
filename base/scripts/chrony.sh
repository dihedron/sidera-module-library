# chrony.sh KEEP OPTIONS SERVER...: chrony asks these servers, and with KEEP=no only
# these: the others in its files become comments, which KEEP=yes takes away again
begin="# BEGIN sidera: base/base.star"
end="# END sidera"
off="#sidera: "

# conf: the main file of chrony
conf() {
	if [ -f /etc/chrony/chrony.conf ]; then echo /etc/chrony/chrony.conf; else echo /etc/chrony.conf; fi
}

# files: all that name servers and are kept over a restart
files() {
	conf
	for file in /etc/chrony/conf.d/*.conf /etc/chrony/sources.d/*.sources /etc/chrony.d/*.conf; do
		[ ! -f "$file" ] || printf '%s\n' "$file"
	done
}

# wanted FILE KEEP OPTIONS SERVER...: FILE as it must be
wanted() {
	awk -v begin="$begin" -v end="$end" -v off="$off" -v keep="$2" '
		$0 == begin { inside = 1 }
		!inside {
			if (index($0, off) == 1) $0 = substr($0, length(off) + 1)
			if (keep == "no" && tolower($1) ~ /^(server|pool|peer|initstepslew)$/) $0 = off $0
			print
		}
		$0 == end { inside = 0 }' "$1"
	[ "$1" = "$(conf)" ] || return 0
	options=$3
	shift 3
	printf '%s\n' "$begin"
	for server; do printf 'server %s iburst%s\n' "$server" "$options"; done
	printf '%s\n' "$end"
}

service() {
	if [ -f /lib/systemd/system/chrony.service ] || [ -f /usr/lib/systemd/system/chrony.service ]; then echo chrony; else echo chronyd; fi
}

enabled() {
	if [ -d /run/systemd/system ]; then
		systemctl is-enabled "$(service)" >/dev/null 2>&1 && systemctl is-active "$(service)" >/dev/null
	else
		[ -e "/etc/runlevels/default/$(service)" ] && rc-service "$(service)" status >/dev/null 2>&1
	fi
}

check() {
	for file in $(files); do
		[ "$(cat "$file")" = "$(wanted "$file" "$@")" ] || return 1
	done
	enabled
}

# answered prints the servers that did: the sixth field says which of the last polls got
# an answer, 0 for none
answered() { chronyc -c -N sources 2>/dev/null | awk -F, '$1 == "^" && $6 != 0 { print $3 }'; }

apply() {
	# Alpine gives it to the account of chronyd, which only reads it
	[ ! -d /etc/chrony ] || chown 0:0 /etc/chrony
	for file in $(files); do
		[ ! -L "$file" ] || sr_fail "$file is a symbolic link" precondition
	done
	saved=$(sr_mktemp -d)
	trap 'rm -rf -- "${saved:?}"' EXIT
	n=0
	for file in $(files); do
		n=$((n + 1))
		cp -p -- "$file" "$saved/$n"
		new=$(wanted "$file" "$@")
		[ "$(cat "$file")" = "$new" ] || printf '%s\n' "$new" | sr_write_atomic "$file" "0$(sr_stat "$file" | cut -d' ' -f1)"
	done
	if [ -d /run/systemd/system ]; then
		systemctl enable "$(service)" >&2
	else
		rc-update -q add "$(service)" default >&2
	fi
	sr_service "$(service)" restart >&2 || true
	shift 2
	tries=0 missing="$*" some=0
	while [ -n "$missing" ] && [ "$tries" -lt 20 ]; do
		sleep 1
		tries=$((tries + 1)) missing=
		got=$(answered)
		for server; do
			if printf '%s\n' "$got" | grep -qxF -e "$server"; then some=1; else missing="$missing $server"; fi
		done
	done
	if [ "$some" = 1 ]; then
		[ -z "$missing" ] || sr_warn "these time servers did not answer in 20 seconds:$missing"
		return 0
	fi
	n=0
	for file in $(files); do
		n=$((n + 1))
		cat "$saved/$n" | sr_write_atomic "$file" "0$(sr_stat "$file" | cut -d' ' -f1)"
	done
	sr_service "$(service)" restart >&2 || true
	sr_fail "no time server answered in 20 seconds, so the host has its old ones again:$missing" unavailable
}
