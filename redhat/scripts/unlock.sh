# unlock.sh PACKAGE...: dnf may change the packages

# check: whether none has a lock. Without the file of the plugin nothing has.
check() {
	[ -s /etc/dnf/plugins/versionlock.list ] || return 0
	locks=$(dnf -q versionlock list)
	for name; do
		! printf '%s\n' "$locks" | sed 's/-[^-]*:.*//' | grep -qxF -e "$name" || return 1
	done
}

apply() { for name; do dnf -q versionlock delete "$name"; done; }
