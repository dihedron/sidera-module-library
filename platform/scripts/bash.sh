# check: no script of the directory $1 asks for /bin/bash. apply: they ask for
# $2; each keeps its mode and its owner.
asks() { head -n 1 "$1" | grep -Eq '^#! ?/bin/bash'; }

check() {
	for f in "$1"/*.sh; do
		! asks "$f" || return 1
	done
}

apply() {
	new=$(mktemp)
	trap 'rm -f "$new"' EXIT
	for f in "$1"/*.sh; do
		asks "$f" || continue
		sed "1s|.*|#!$2|" "$f" >"$new"
		cat "$new" >"$f"
	done
}
