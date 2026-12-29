# dnf.sh plan|install SECURITY EXCLUDE REMOVALS: the updates of Enterprise Linux. The
# arguments and what plan prints are those of apt.sh.
export LC_ALL=C

# settled: waits for an update that an earlier run started and did not see the end of
settled() {
	[ -d /run/systemd/system ] || return 0
	while [ "$(systemctl show -p ActiveState sidera-updates.service)" != ActiveState=inactive ] &&
		[ "$(systemctl show -p ActiveState sidera-updates.service)" != ActiveState=failed ]; do
		sleep 2
	done
}

# available ARGUMENT...: "NAME.ARCH NEW" of the packages with a newer version, but for
# those that a lock keeps
available() {
	code=0
	found=$(dnf -q "$@" check-update) || code=$?
	[ "$code" = 0 ] || [ "$code" = 100 ] || return "$code"
	# dnf breaks a line that is too long after the name
	printf '%s\n' "$found" | awk '
		/^Obsoleting/ { exit }
		{ for (i = 1; i <= NF; i++) { word[++n] = $i; if (n == 3) { print word[1], word[2]; n = 0 } } }'
}

# transaction: "install NAME.ARCH NEW" and "remove NAME.ARCH" of what dnf would do,
# out of the table that it shows before it asks. $options has its options.
transaction() {
	code=0
	# shellcheck disable=SC2086 # several options, none of which has a blank
	table=$(dnf --assumeno $options upgrade 2>"$dir/said") || code=$?
	if [ "$code" != 0 ] && ! grep -q '^Operation aborted' "$dir/said"; then
		cat "$dir/said" >&2
		return "$code"
	fi
	printf '%s\n' "$table" | awk '
		/^Transaction Summary/ { exit }
		/^(Installing|Upgrading|Downgrading|Reinstalling).*:$/ { what = "install"; n = 0; next }
		/^Removing.*:$/ { what = "remove"; n = 0; next }
		/^[A-Z].*:$/ { what = ""; next }
		what == "" { next }
		$1 == "replacing" { print "remove", $2; next }
		{ for (i = 1; i <= NF; i++) word[++n] = $i }
		n >= 6 { print what, word[1] "." word[2], word[3]; n = 0 }'
}

# old NAME.ARCH: the newest version of it that is installed
old() { rpm -q --qf '%|EPOCH?{%{EPOCH}:}|%{VERSION}-%{RELEASE}\n' "$1" 2>/dev/null | sed -n '$p'; }

# changes: what dnf would do, in the words of plan
changes() {
	transaction >"$dir/table" || return
	installs=$(sed -n 's/^install \([^ ]*\) .*/\1/p' "$dir/table")
	while read -r what name new; do
		case $what in
		install)
			if rpm -q "$name" >/dev/null 2>&1; then
				echo "update ${name%.*} $(old "$name") $new"
			else
				echo "new ${name%.*} $new"
			fi
			;;
		# an old kernel makes room for the new one
		remove) printf '%s\n' "$installs" | grep -qxF "$name" || echo "remove ${name%.*}" ;;
		esac
	done <"$dir/table"
}

plan() {
	# dnf cannot say which repository did not answer unless all of them must
	dnf -q "--setopt=*.skip_if_unavailable=0" makecache --refresh >&2
	changes
	set --
	[ -z "$security" ] || set -- --security
	available "$@" >"$dir/free"
	available "$@" --disableplugin=versionlock >"$dir/all"
	while read -r name new; do
		grep -q "^$name " "$dir/free" || echo "held ${name%.*} $(old "$name") $new"
	done <"$dir/all"
	available --security --disableplugin=versionlock | sed 's/^\(.*\)\.[^. ]* .*/security \1/'
}

settled
dir=$(sr_mktemp -d)
trap 'rm -rf -- "${dir:?}"' EXIT
security=$2
removals=$4
options=
[ -z "$security" ] || options="$options --security"
for name in $3; do options="$options --exclude=$name"; done
# without it dnf removes only what another package takes the place of
[ -z "$removals" ] || options="$options --allowerasing"
case $1 in
plan) plan ;;
install)
	changes >"$dir/plan"
	sed -n 's/^remove //p' "$dir/plan" | while read -r name; do
		case " $removals " in
		*" $name "*) ;;
		*) sr_fail "the update would remove $name, which removals does not name" precondition ;;
		esac
	done
	# shellcheck disable=SC2086 # as above
	if [ -d /run/systemd/system ]; then
		# in a unit of its own: neither the end of the connection nor that of the run
		# stops it halfway then
		code=0
		systemd-run --quiet --wait --collect --unit=sidera-updates --setenv=LC_ALL=C \
			/usr/bin/dnf -y -q $options upgrade || code=$?
		if [ "$code" != 0 ]; then
			journalctl -q --no-pager -o cat -n 40 -u sidera-updates.service >&2
			exit "$code"
		fi
	else
		dnf -y -q $options upgrade >&2
	fi
	find /etc -name '*.rpmnew' -newer "$dir/plan" 2>/dev/null
	;;
esac
