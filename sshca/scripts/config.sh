# config.sh NAME WANT...: sshd reads the settings TEXT from a file of their own, and
# they are in force. WANT are lines as "sshd -T" prints them. Without TEXT, the file is
# not there. A change that sshd does not take is undone.
file=/etc/ssh/sshd_config.d/10-sidera-$1.conf
shift

# in_force WANT...: what sshd would do for the account that sidera signs in as
in_force() {
	[ "$#" -gt 0 ] || return 0
	who=${SUDO_USER:-${DOAS_USER:-$(id -un)}}
	now=$(sshd -T -C "user=$who,host=localhost,addr=127.0.0.1" 2>&1) || return 1
	for want in "$@"; do
		printf '%s\n' "$now" | grep -qixF -- "$want" || return 1
	done
}

is() {
	if [ -z "$TEXT" ]; then
		[ ! -e "$file" ] && [ ! -L "$file" ]
		return
	fi
	[ -f "$file" ] && [ ! -L "$file" ] && [ "$(cat "$file")" = "$TEXT" ]
}

check() {
	sr_have sshd || sr_missing sshd
	is && in_force "$@"
}

# reload: open connections stay as they are
reload() {
	if [ -d /run/systemd/system ]; then
		for unit in sshd ssh; do # both, as one may be the other's alias
			if systemctl is-active --quiet "$unit.service"; then
				systemctl reload "$unit.service"
				return
			fi
		done
		sr_fail "neither sshd.service nor ssh.service runs" precondition
	elif sr_have rc-service; then
		rc-service sshd reload
	else
		sr_fail "the host has neither systemd nor OpenRC" precondition
	fi
}

# back: the settings as they were
back() {
	if [ -f "$work/old" ]; then
		sr_write_atomic "$file" 0600 0:0 <"$work/old"
	else
		rm -f -- "$file"
	fi
}

apply() {
	sr_have sshd || sr_missing sshd
	said=$(sshd -t 2>&1) || sr_fail "the configuration of sshd has a mistake already: $said" precondition
	[ -d "${file%/*}" ] || sr_fail "${file%/*} is not there: this needs OpenSSH 8.2 or later, whose sshd_config includes it" precondition
	[ ! -L "$file" ] || sr_fail "$file is a symbolic link" precondition
	work=$(sr_mktemp -d)
	trap 'rm -rf -- "${work:?}"' EXIT
	[ ! -f "$file" ] || cat "$file" >"$work/old"
	if [ -n "$TEXT" ]; then
		printf '%s\n' "$TEXT" | sr_write_atomic "$file" 0600 0:0
	else
		rm -f -- "$file"
	fi
	if ! said=$(sshd -t 2>&1); then
		back
		sr_fail "sshd refuses the settings, and nothing was changed: $said" precondition
	fi
	if ! in_force "$@"; then
		back
		grep -qi '^[[:space:]]*include[[:space:]].*/sshd_config\.d/' /etc/ssh/sshd_config ||
			sr_fail "nothing was changed: /etc/ssh/sshd_config lacks the line 'Include /etc/ssh/sshd_config.d/*.conf', which goes on top" precondition
		sr_fail "another setting of sshd wins, and nothing was changed: look for ${1%% *} in /etc/ssh/sshd_config and the files that it includes" precondition
	fi
	if ! said=$(reload 2>&1); then
		back
		reload >&2 || true
		sr_fail "sshd does not read its settings again, and nothing was changed: $said" precondition
	fi
}
