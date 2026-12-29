# apk.sh plan|install "" EXCLUDE REMOVALS: the updates of Alpine. The arguments and what
# plan prints are those of apt.sh, but for security, which its repositories do not know.
exclude=$3
removals=$4

# upgrade ARGUMENT...: all packages but those in $exclude
upgrade() {
	if [ -n "$exclude" ]; then
		# shellcheck disable=SC2086 # several names
		apk upgrade --no-self-upgrade "$@" --ignore $exclude
	else
		apk upgrade --no-self-upgrade "$@"
	fi
}

# changes: out of lines such as "(1/5) Upgrading busybox (1.38.0-r9 -> 1.38.0-r13)"
changes() {
	upgrade -s | awk '
		$2 == "Upgrading" || $2 == "Downgrading" { print "update", $3, substr($4, 2), substr($6, 1, length($6) - 1) }
		$2 == "Installing" { print "new", $3, substr($4, 2, length($4) - 2) }
		$2 == "Purging" { print "remove", $3 }'
}

case $1 in
plan)
	apk update >&2
	found=$(changes)
	printf '%s\n' "$found"
	# a newer one that does not come: /etc/apk/world has a version for the package
	apk version -l '<' | sed -n 's/^\(.*\)-\([0-9][^- ]*-r[0-9]*\) *< *\([^ ]*\).*/\1 \2 \3/p' |
		while read -r name old new; do
			case " $exclude " in *" $name "*) continue ;; esac
			printf '%s\n' "$found" | grep -q "^update $name " || echo "held $name $old $new"
		done
	;;
install)
	for name in $(changes | sed -n 's/^remove //p'); do
		case " $removals " in
		*" $name "*) ;;
		*) sr_fail "the update would remove $name, which removals does not name" precondition ;;
		esac
	done
	marker=$(sr_mktemp)
	upgrade >&2
	find /etc -name '*.apk-new' -newer "$marker" 2>/dev/null
	rm -f -- "$marker"
	;;
esac
