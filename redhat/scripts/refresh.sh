# refresh.sh NAME: whether the repository NAME answers

# check: dnf has its metadata, however old they are
check() {
	[ -f "/etc/yum.repos.d/$1.repo" ] && dnf -q -C --repo="$1" repoinfo >/dev/null 2>&1
}

# apply: asks this repository only, so that one that is broken and not ours does
# not count
apply() { dnf -q -y --repo="$1" makecache; }
