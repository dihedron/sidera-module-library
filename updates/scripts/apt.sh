# apt.sh plan|install SECURITY EXCLUDE REMOVALS: the updates of Debian and Ubuntu.
# SECURITY is yes for only those, EXCLUDE has the packages that stay as they are, and
# REMOVALS those that may go, with blanks between. plan prints a line for each: "update
# NAME OLD NEW", "new NAME VERSION", "remove NAME", "held NAME OLD NEW", "security
# NAME", and "repair" if an earlier run was cut off.
security=$2
exclude=$3
removals=$4
export LC_ALL=C

# settled: waits for an update that an earlier run started and did not see the end of
settled() {
	[ -d /run/systemd/system ] || return 0
	while [ "$(systemctl show -p ActiveState sidera-updates.service)" != ActiveState=inactive ] &&
		[ "$(systemctl show -p ActiveState sidera-updates.service)" != ActiveState=failed ]; do
		sleep 2
	done
}

# pins yes|"": what apt may choose from. Every repository but those of security gets a
# negative priority, so that apt offers what they hold also when the others have a
# newer version. What the host's own file says comes after it.
pins() {
	if [ "$1" = yes ]; then
		printf 'Package: *\nPin: release a=now\nPin-Priority: 100\n\n'
		for release in 'a=*-security' 'n=*-security' 'l=Debian-Security'; do
			printf 'Package: *\nPin: release %s\nPin-Priority: 500\n\n' "$release"
		done
		printf 'Package: *\nPin: release *\nPin-Priority: -1\n\n'
	fi
	for name in $exclude; do
		version=$(dpkg-query -W -f '${Version}\n' "$name" 2>/dev/null | sed 1q)
		[ -z "$version" ] || printf 'Package: %s\nPin: version %s\nPin-Priority: 1001\n\n' "$name" "$version"
	done
	[ ! -f /etc/apt/preferences ] || cat /etc/apt/preferences
}

# kept PINS: the packages that apt keeps back by itself, as their newer version needs
# another one to go; not those on hold
kept() {
	holds=$(apt-mark showhold)
	apt-get -s -o Dir::Etc::Preferences="$1" dist-upgrade | awk '
		/^The following packages have been kept back:/ { on = 1; next }
		!/^ / { on = 0 }
		on { for (i = 1; i <= NF; i++) print $i }' |
		while read -r name; do
			printf '%s\n' "$holds" | grep -qxF "$name" || printf '%s\n' "$name"
		done
}

# asked PINS: those that apt is asked for by name, as packages may go for them
asked() { [ -z "$removals" ] || kept "$1"; }

# changes PINS: what apt would do
changes() {
	# shellcheck disable=SC2046 # several names
	apt-get -s -o Dir::Etc::Preferences="$1" dist-upgrade $(asked "$1") | awk '
		$1 == "Inst" && $3 ~ /^\[/ { print "update", $2, substr($3, 2, length($3) - 2), substr($4, 2) }
		$1 == "Inst" && $3 ~ /^\(/ { print "new", $2, substr($3, 2) }
		$1 == "Remv" { print "remove", $2 }'
}

# waiting PINS: "NAME OLD NEW" of the packages that have a newer version, and stay:
# those on hold, and those that apt keeps back
waiting() {
	for name in $(apt-mark showhold) $([ -n "$removals" ] || kept "$1"); do
		apt-cache -o Dir::Etc::Preferences="$1" policy "$name" | awk -v name="$name" '
			$1 == "Installed:" { old = $2 }
			$1 == "Candidate:" && old != "(none)" && $2 != "(none)" && $2 != old { print name, old, $2 }'
	done
}

plan() {
	dir=$(sr_mktemp -d)
	pins "$security" >"$dir/pins"
	pins yes >"$dir/security"
	# apt drops its rights for some of this
	chmod 755 "$dir"
	[ -z "$(dpkg --audit)" ] || echo repair
	changes "$dir/pins"
	waiting "$dir/pins" | sed 's/^/held /'
	{
		changes "$dir/security" | sed -n 's/^update //p'
		waiting "$dir/security"
	} | sed 's/^\([^ ]*\) .*/security \1/'
	rm -rf -- "${dir:?}"
}

# upgrade ARGUMENT...: apt-get, in a unit of its own where there is systemd: neither
# the end of the connection nor that of the run stops it halfway then
upgrade() {
	if [ ! -d /run/systemd/system ]; then
		apt-get "$@" >&2
		return
	fi
	code=0
	systemd-run --quiet --wait --collect --unit=sidera-updates --setenv=DEBIAN_FRONTEND=noninteractive \
		--setenv=NEEDRESTART_SUSPEND=1 --setenv=LC_ALL=C /usr/bin/apt-get "$@" || code=$?
	[ "$code" = 0 ] || journalctl -q --no-pager -o cat -n 40 -u sidera-updates.service >&2
	return "$code"
}

settled
case $1 in
plan)
	if ! said=$(apt-get -q -o DPkg::Lock::Timeout=120 -o APT::Update::Error-Mode=any update 2>&1); then
		# without the warnings, which can be many
		printf '%s\n' "$said" | grep '^E:' >&2
		sr_fail "apt cannot get the lists of all repositories"
	fi
	plan
	;;
install)
	export DEBIAN_FRONTEND=noninteractive NEEDRESTART_SUSPEND=1
	dpkg --force-confdef --force-confold --configure -a >&2
	# not a temporary file: apt may outlive this script
	pins=/run/sidera-updates.pins
	pins "$security" >"$pins"
	remove=
	for name in $(changes "$pins" | sed -n 's/^remove //p'); do
		case " $removals " in
		*" $name "*) remove=yes ;;
		*) sr_fail "the update would remove $name, which removals does not name" precondition ;;
		esac
	done
	# shellcheck disable=SC2046 # several names
	set -- dist-upgrade $(asked "$pins")
	[ "$remove" = yes ] || set -- --no-remove "$@"
	upgrade -y -q -o Dir::Etc::Preferences="$pins" -o DPkg::Lock::Timeout=120 \
		-o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold "$@"
	find /etc -name '*.dpkg-dist' -newer "$pins" 2>/dev/null
	rm -f -- "$pins"
	;;
esac
