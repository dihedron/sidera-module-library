# lock.sh PACKAGE...: dnf keeps each package at the version that is installed

installed() { rpm -q --qf '%{NAME}-%{EPOCHNUM}:%{VERSION}-%{RELEASE}.*\n' "$1"; }

# locked NAME: the locks of that package, out of $locks
locked() {
	printf '%s\n' "$locks" | while read -r lock; do
		[ "${lock%-*:*}" != "$1" ] || printf '%s\n' "$lock"
	done
}

# check: whether each has a lock on what is installed, and no other
check() {
	locks=$(dnf -q versionlock list) || return 1
	for name; do
		want=$(installed "$name") || return 1
		[ "$(locked "$name" | sort)" = "$(printf '%s\n' "$want" | sort)" ] || return 1
	done
}

# apply: an older lock goes first, or it would keep the older version too
apply() {
	locks=$(dnf -q versionlock list)
	for name; do
		installed "$name" >/dev/null || sr_fail "$name is not installed, so it has no version to stay at" precondition
		[ -z "$(locked "$name")" ] || dnf -q versionlock delete "$name"
		dnf -q versionlock add "$name"
	done
}
