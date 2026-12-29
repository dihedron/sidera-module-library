# refresh.sh NAME: the lists of packages of one repository, NAME.sources

# releases: the files in which apt keeps what the repository says about itself,
# one for each URI and suite
releases() {
	apt-get --print-uris -o Dir::Etc::sourcelist="$1" -o Dir::Etc::sourceparts=- update |
		sed -n "s/^'[^']*' \([^ ]*InRelease\) .*/\1/p"
}

# check: whether all of them are there, and apt can read all its sources
check() {
	list=/etc/apt/sources.list.d/$1.sources
	[ -f "$list" ] || return 1
	names=$(releases "$list")
	[ -n "$names" ] || return 1
	for name in $names; do
		name=/var/lib/apt/lists/$name
		[ -s "$name" ] || [ -s "${name%InRelease}Release" ] || return 1
	done
	apt-get indextargets >/dev/null 2>&1
}

# apply: two files that name the same repository with different keys stop apt
# altogether, so ours goes again if it is the cause. Then it asks this repository
# only, so that one that is broken and not ours does not count.
apply() {
	list=/etc/apt/sources.list.d/$1.sources
	if ! said=$(apt-get indextargets 2>&1 >/dev/null); then
		mv -f -- "$list" "$list.off"
		if apt-get indextargets >/dev/null 2>&1; then
			rm -f -- "$list.off"
			sr_fail "apt cannot work with $list, which is removed again: $said" precondition
		fi
		mv -f -- "$list.off" "$list"
		sr_fail "apt cannot read its sources: $said" precondition
	fi
	apt-get -q -o DPkg::Lock::Timeout=120 -o Dir::Etc::sourcelist="$list" -o Dir::Etc::sourceparts=- \
		-o APT::Get::List-Cleanup=0 -o APT::Update::Error-Mode=any update >&2
}
