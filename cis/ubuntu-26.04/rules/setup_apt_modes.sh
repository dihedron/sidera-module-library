# Only root changes the package sources, keys and passwords of APT, and only
# root and its group read the passwords.

# wrong: the files and directories that somebody else could change or read.
wrong() {
	{
		find /etc/apt/trusted.gpg.d /etc/apt/auth.conf.d /etc/apt/sources.list.d /usr/share/keyrings \
			-maxdepth 1 ! -type l \( ! -user root -o ! -group root -o -perm /022 \) || :
		find /etc/apt/auth.conf.d -maxdepth 1 -type f -perm /0137 || :
	} 2>/dev/null
}

check() {
	[ -z "$(wrong)" ]
}

apply() {
	wrong | while IFS= read -r f; do
		chown root:root "$f"
		chmod go-w "$f"
		case $f in
		/etc/apt/auth.conf.d/*) chmod u-x,g-wx,o-rwx "$f" ;;
		esac
	done
}
