# ufw is on, with the rules that the arguments ask for and no others.
# $1: whether what goes out is allowed, "allow" or "deny"; with "deny", TCP and
# UDP still go out. $2: the same for what is forwarded. Then the TCP ports open.

# wanted: the rules, as "ufw show added" prints them.
wanted() {
	[ "$1" = allow ] || printf 'allow out to any proto %s\n' tcp udp
	shift 2
	printf 'allow %s/tcp\n' "$@"
}

added() { ufw show added | sed -n 's/^ufw //p'; }

# policy NAME: what ufw does by default with a kind of packets.
policy() { sed -n "s/^DEFAULT_$1_POLICY=//p" /etc/default/ufw | tr -d '"'; }

# word POLICY: the same, as an argument of ufw.
word() { if [ "$1" = ACCEPT ]; then echo allow; else echo deny; fi; }

check() {
	ufw status | grep -qx 'Status: active'
	[ "$(word "$(policy INPUT)")" = deny ]
	[ "$(word "$(policy OUTPUT)")" = "$1" ]
	[ "$(word "$(policy FORWARD)")" = "$2" ]
	[ "$(wanted "$@" | sort)" = "$(added | sort)" ]
}

# The rules come before the policies: with ufw on, a policy acts at once.
apply() {
	# shellcheck disable=SC2086 # a rule is a list of words
	wanted "$@" | while IFS= read -r rule; do ufw $rule </dev/null; done
	list=$(wanted "$@")
	added | while IFS= read -r rule; do
		if printf '%s\n' "$list" | grep -qxF -- "$rule"; then continue; fi
		# shellcheck disable=SC2086
		ufw delete ${rule% comment *} </dev/null
	done
	ufw default deny incoming
	ufw default "$1" outgoing
	ufw default "$2" routed
	ufw --force enable
}
