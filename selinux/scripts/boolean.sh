# boolean.sh NAME on|off: a boolean of the policy, now and after the next start

# state: "NOW LATER" of the boolean, or nothing if the policy has none of that name
state() { semanage boolean -l -n | sed -n "s/^$1  *(\([a-z]*\) *, *\([a-z]*\)).*/\1 \2/p"; }

check() {
	command -v semanage >/dev/null 2>&1 || return 1
	[ "$(state "$1")" = "$2 $2" ]
}

apply() {
	[ -n "$(state "$1")" ] || sr_fail "the policy of this host has no boolean $1" not_found
	setsebool -P "$1" "$2"
}
