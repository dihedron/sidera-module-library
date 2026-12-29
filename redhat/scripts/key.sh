# key.sh import|remove: the public keys in $KEY, among those that rpm trusts

# keys: their names in rpm's database, a line each. rpm itself says so, with a
# database of its own that goes at once, as a host may not have gpg.
keys() {
	dir=$(sr_mktemp -d)
	printf '%s\n' "$KEY" >"$dir/key"
	code=0
	rpm --dbpath "$dir/db" --import "$dir/key" >&2 || code=$?
	[ "$code" != 0 ] || rpm --dbpath "$dir/db" -q gpg-pubkey || code=$?
	rm -rf -- "${dir:?}"
	return "$code"
}

check() {
	names=$(keys) || sr_fail "rpm cannot read the key" invalid_argument
	for name in $names; do
		if rpm -q "$name" >/dev/null 2>&1; then is=import; else is=remove; fi
		[ "$is" = "$1" ] || return 1
	done
}

apply() {
	if [ "$1" = import ]; then
		dir=$(sr_mktemp -d)
		printf '%s\n' "$KEY" >"$dir/key"
		code=0
		rpm --import "$dir/key" || code=$?
		rm -rf -- "${dir:?}"
		return "$code"
	fi
	names=$(keys)
	for name in $names; do
		! rpm -q "$name" >/dev/null 2>&1 || rpm -e --allmatches "$name"
	done
}
