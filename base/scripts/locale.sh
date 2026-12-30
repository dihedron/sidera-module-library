# locale.sh DEFAULT [OTHER...]: the host has these locales, and new sessions the first

# has NAME: C.UTF-8 is in the C library, or in a file of it
has() {
	want=$(printf '%s\n' "$1" | sed 's/UTF-8/utf8/')
	locale -a 2>/dev/null | grep -qxF -e "$want" -e "$1"
}

# file: where the default is; some systems have a link from one to the other
file() {
	if [ -f /etc/default/locale ] && [ ! -L /etc/default/locale ] || [ ! -f /etc/locale.conf ] && [ -d /etc/default ] && [ -f /etc/debian_version ]; then
		echo /etc/default/locale
	else
		echo /etc/locale.conf
	fi
}

check() {
	for name; do has "$name" || return 1; done
	file=$(file)
	[ -f "$file" ] && [ "$(sed -n 's/^LANG=//p' "$file" | tr -d "\"'")" = "$1" ]
}

apply() {
	if [ -f /etc/locale.gen ]; then
		made=0
		for name; do
			has "$name" && continue
			made=1
			line="$name UTF-8"
			grep -qxF -e "$line" /etc/locale.gen && continue
			grep -qxF -e "$line" /usr/share/i18n/SUPPORTED || sr_fail "this host does not know the locale $name" invalid_argument
			{
				cat /etc/locale.gen
				printf '%s\n' "$line"
			} | sr_write_atomic /etc/locale.gen 0644
		done
		[ "$made" = 0 ] || locale-gen >&2
	fi
	for name; do has "$name" || sr_fail "this host does not know the locale $name" invalid_argument; done
	file=$(file)
	{
		[ ! -f "$file" ] || sed '/^LANG=/d' "$file"
		printf 'LANG=%s\n' "$1"
	} | sr_write_atomic "$file" 0644
}
