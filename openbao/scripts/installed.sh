# installed.sh: the release of the module's OpenBao on the host, or nothing
[ ! -x /usr/local/bin/bao ] || /usr/local/bin/bao version | sed 's/^OpenBao v\([0-9.]*\).*/\1/'
