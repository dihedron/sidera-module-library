# check: /usr/local/bin/bao is OpenBao $1. apply: take it from the release's
# archive $2, into place at once, so that a running server keeps its own.
check() {
	[ -x /usr/local/bin/bao ] || return 1
	v=$(/usr/local/bin/bao version) || return 1
	case "$v " in "OpenBao v$1 "* | "OpenBao v$1,"*) return 0 ;; esac
	return 1
}

apply() {
	trap 'rm -f /usr/local/bin/bao.new' EXIT
	tar -xzOf "$2" bao >/usr/local/bin/bao.new
	chmod 0755 /usr/local/bin/bao.new
	mv /usr/local/bin/bao.new /usr/local/bin/bao
}
