# key.sh import|update|remove: the public keys in $KEY, among those that rpm trusts.
# update replaces those that it has, and adds none.

# known DB NAME: a key as a database has it. When its owner extends its life, it keeps
# its name, gpg-pubkey-ID, but not its text, nor in some versions of rpm its release.
known() { rpm ${1:+--dbpath "$1"} -q --qf '%{RELEASE} %{DESCRIPTION}\n' "$2" 2>/dev/null; }

# keys: for each key in $KEY its name in rpm's database, and how it is there: same,
# other or missing. rpm itself reads them, with a database of its own that goes at
# once, as a host may not have gpg.
keys() {
	dir=$(sr_mktemp -d)
	printf '%s\n' "$KEY" >"$dir/key"
	code=0
	rpm --dbpath "$dir/db" --import "$dir/key" >&2 || code=$?
	[ "$code" != 0 ] || names=$(rpm --dbpath "$dir/db" -q --qf '%{NAME}-%{VERSION}\n' gpg-pubkey) || code=$?
	if [ "$code" = 0 ]; then
		for name in $names; do
			if ! rpm -q "$name" >/dev/null 2>&1; then
				echo "$name missing"
			elif [ "$(known "" "$name")" = "$(known "$dir/db" "$name")" ]; then
				echo "$name same"
			else
				echo "$name other"
			fi
		done
	fi
	rm -rf -- "${dir:?}"
	return "$code"
}

check() {
	found=$(keys) || sr_fail "rpm cannot read the key" invalid_argument
	case $1 in
	import) ! printf '%s\n' "$found" | grep -qv ' same$' ;;
	update) ! printf '%s\n' "$found" | grep -q ' other$' ;;
	remove) ! printf '%s\n' "$found" | grep -qv ' missing$' ;;
	esac
}

apply() {
	keys | while read -r name is; do
		case $1:$is in
		remove:same | remove:other | import:other | update:other) rpm -e --allmatches "$name" ;;
		esac
	done
	[ "$1" != remove ] || return 0
	# rpm says nothing and does nothing for a key that it has, hence the removal above
	dir=$(sr_mktemp -d)
	printf '%s\n' "$KEY" >"$dir/key"
	code=0
	rpm --import "$dir/key" || code=$?
	rm -rf -- "${dir:?}"
	return "$code"
}
