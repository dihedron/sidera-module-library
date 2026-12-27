# version.sh: the version of slapd, or nothing if it is not installed
{
	[ ! -x /usr/sbin/slapd ] || /usr/sbin/slapd -VV
	[ ! -x /usr/local/libexec/slapd ] || /usr/local/libexec/slapd -VV
} 2>&1 | sed -n 's/.*slapd \([0-9][0-9.]*\).*/\1/p' | head -n 1
