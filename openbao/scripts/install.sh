# check: /usr/local/bin/bao is OpenBao $1. apply: take it from the release's
# archive $2, into place at once, so that a running server keeps its own.
check() {
	[ -x /usr/local/bin/bao ] || return 1
	v=$(/usr/local/bin/bao version) || return 1
	case "$v " in "OpenBao v$1 "* | "OpenBao v$1,"*) return 0 ;; esac
	return 1
}

apply() {
	mkdir -p /usr/local/bin # NetBSD has none
	# a directory: OpenBSD's tar cannot write to standard output
	new=$(mktemp -d /usr/local/bin/.bao.XXXXXXXX)
	trap 'rm -rf "$new"' EXIT
	(cd "$new" && tar -xzf "$2" bao)
	chown 0:0 "$new/bao"
	chmod 0755 "$new/bao"
	mv "$new/bao" /usr/local/bin/bao
}
