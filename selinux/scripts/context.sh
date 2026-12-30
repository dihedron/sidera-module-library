# context.sh PATTERN TYPE BASE: the label of what the pattern covers. Without a TYPE
# the rule goes. BASE is the directory or file that the pattern begins with.

# rule: the type that the rules of this host, and not those of the policy, give to
# exactly this pattern
rule() {
	semanage fcontext -l -C -n | while read -r pattern rest; do
		[ "$pattern" = "$1" ] || continue
		rest=${rest##* }                             # user:role:type:level
		rest=${rest#*:*:}
		printf '%s\n' "${rest%%:*}"
	done
}

# wrong BASE: what has another type than the rules say. -F also looks at files whose
# type counts as chosen by a person, such as container_file_t, and at the user in
# the label, which differs in most new files and does not matter.
wrong() {
	[ -e "$1" ] || return 0
	restorecon -RnvF "$1" | while read -r line; do # Would relabel FILE from LABEL to LABEL
		to=${line##* to } from=${line% to *}
		to=${to#*:*:} from=${from##* from }
		from=${from#*:*:}
		[ "${from%%:*}" = "${to%%:*}" ] || printf '%s\n' "$line"
	done
}

check() {
	command -v semanage >/dev/null 2>&1 || return 1
	[ "$(rule "$1")" = "$2" ] || return 1
	[ -z "$2" ] || [ -z "$(wrong "$3")" ]
}

apply() {
	has=$(rule "$1")
	if [ -z "$2" ]; then
		semanage fcontext -d "$1"
	elif [ "$has" != "$2" ]; then
		# -a refuses a pattern that the policy has already, and -m one that it lacks
		semanage fcontext -a -t "$2" "$1" 2>/dev/null || semanage fcontext -m -t "$2" "$1"
	fi
	[ ! -e "$3" ] || restorecon -RF "$3"
}
