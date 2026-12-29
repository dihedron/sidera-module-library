# The package sources of APT use HTTPS. When APT cannot read them that way, the
# old ones come back, and the script fails.

# plain: the files with a source that does not.
plain() {
	for f in /etc/apt/sources.list /etc/apt/sources.list.d/*.list /etc/apt/sources.list.d/*.sources; do
		if [ -f "$f" ] && grep -qE '^[^#]*http://' "$f"; then echo "$f"; fi
	done
}

check() {
	[ -z "$(plain)" ]
}

apply() {
	old=$(mktemp -d)
	plain | while IFS= read -r f; do
		cp -p "$f" "$old/"
		sed -i -E '/^[[:space:]]*#/!s#http://#https://#g' "$f"
	done
	if apt-get -qq update --error-on=any; then
		rm -r "$old"
		return
	fi
	for f in "$old"/*; do
		case $f in
		*/sources.list) cp -p "$f" /etc/apt/ ;;
		*) cp -p "$f" /etc/apt/sources.list.d/ ;;
		esac
	done
	rm -r "$old"
	sr_fail "APT cannot read its package sources over HTTPS: give it others, or set apt_https = false" precondition
}
