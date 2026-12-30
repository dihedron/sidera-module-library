# port.sh PROTOCOL PORT TYPE REPLACE: which services may listen on a port. Without a
# TYPE the rule of this host goes.

# has PROTOCOL PORT [-C]: the types that name exactly this port, all or only those of
# this host. The lists have lines such as: http_port_t  tcp  80, 81, 8000-8010
has() {
	semanage port -l -n ${3:+"$3"} | while read -r type protocol ports; do
		[ "$protocol" = "$1" ] || continue
		case ", $ports," in *", $2,"*) printf '%s\n' "$type" ;; esac
	done
}

# type_of PROTOCOL PORT: the type that counts: a rule of this host comes before the policy
type_of() {
	here=$(has "$1" "$2" -C)
	printf '%s\n' "${here:-$(has "$1" "$2")}"
}

check() {
	command -v semanage >/dev/null 2>&1 || return 1
	if [ -z "$3" ]; then
		[ -z "$(has "$1" "$2" -C)" ]
	else
		[ "$(type_of "$1" "$2")" = "$3" ]
	fi
}

apply() {
	if [ -z "$3" ]; then
		semanage port -d -p "$1" "$2"
		return
	fi
	now=$(type_of "$1" "$2")
	if [ -z "$now" ]; then
		semanage port -a -t "$3" -p "$1" "$2"
	elif [ "$4" = yes ]; then
		semanage port -m -t "$3" -p "$1" "$2"
	else
		sr_fail "$1 port $2 is $now already: replace = True takes it for $3" precondition
	fi
}
