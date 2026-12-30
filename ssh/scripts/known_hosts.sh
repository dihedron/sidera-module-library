# known_hosts.sh FILE ENTRY: the keys that ssh takes for the host ENTRY, a name or
# [name]:port, are the lines of KEYS and no others. FILE is a path, or "own" for the
# file of the account that this runs as.

file() {
	if [ "$1" != own ]; then
		printf '%s\n' "$1"
		return
	fi
	if sr_have getent; then
		entry=$(getent passwd "$(id -un)") || entry=
	else
		entry=$(k=$(id -un) awk -F: '$1 == ENVIRON["k"] { print; exit }' /etc/passwd)
	fi
	home=$(printf '%s\n' "$entry" | cut -d: -f6)
	[ -d "$home" ] || sr_fail "the home directory of $(id -un) is not there: ${home:-none}" precondition
	printf '%s\n' "$home/.ssh/known_hosts"
}

# found FILE ENTRY: the lines that hold for the host, also those with a hashed name or
# a pattern, but not the authorities of certificates and the revoked keys
found() { [ ! -f "$1" ] || ssh-keygen -F "$2" -f "$1" 2>/dev/null | sed '/^[#@]/d'; }

# kinds: the type and the key of each line of KEYS
kinds() { printf '%s\n' "$KEYS" | awk 'NF { print $1, $2 }' | sort -u; }

right() { [ "$(found "$1" "$2" | awk '{ print $2, $3 }' | sort -u)" = "$(kinds)" ]; }

check() {
	sr_have ssh-keygen || sr_missing ssh-keygen
	at=$(file "$1")
	right "$at" "$2"
}

apply() {
	at=$(file "$1") mode=0644
	[ ! -L "$at" ] || sr_fail "$at is a symbolic link" precondition
	work=$(sr_mktemp -d)
	trap 'rm -rf -- "${work:?}"' EXIT
	if [ -n "$KEYS" ]; then
		kinds >"$work/keys"
		[ "$(ssh-keygen -l -f "$work/keys" 2>/dev/null | awk 'END { print NR }')" = "$(awk 'END { print NR }' "$work/keys")" ] ||
			sr_fail "keys: one of them is no public key" invalid_argument
	fi
	if [ "$1" = own ]; then
		mode=0600
		if [ ! -d "${at%/*}" ]; then
			mkdir -m 0700 "${at%/*}"
			! sr_have restorecon || restorecon "${at%/*}" >&2 || true
		fi
	fi
	[ ! -f "$at" ] || cat "$at" >"$work/old"
	[ -f "$work/old" ] || : >"$work/old"
	# a line may name several hosts: the others keep it
	{
		hashed=$(found "$at" "$2" | sed -n '/^|/p') entry=$2 awk '
			BEGIN { n = split(ENVIRON["hashed"], h, "\n"); for (i = 1; i <= n; i++) drop[h[i]] = 1 }
			/^[ \t]*($|#|@)/ { print; next }
			/^\|/ { if (!($0 in drop)) print; next }
			{
				n = split($1, names, ","); left = ""; gone = 0
				for (i = 1; i <= n; i++)
					if (tolower(names[i]) == ENVIRON["entry"]) gone = 1
					else left = left (left == "" ? "" : ",") names[i]
				if (!gone) { print; next }
				if (left == "") next
				sub(/^[ \t]*[^ \t]+/, "")
				print left $0
			}' "$work/old"
		[ -z "$KEYS" ] || entry=$2 awk '{ print ENVIRON["entry"], $0 }' "$work/keys"
	} >"$work/new"
	right "$work/new" "$2" || sr_fail "$at has a line with a pattern that also gives keys to $2: change it by hand" precondition
	sr_write_atomic "$at" "$mode" <"$work/new"
}
