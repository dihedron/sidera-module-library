# rpm.sh FILE PACKAGE VERSION: installs a file, with what it depends on

# check: whether one of the installed versions is $3: with or without the release
# and the epoch
check() {
	have=$(rpm -q --qf '%{VERSION}\n%{VERSION}-%{RELEASE}\n%{EPOCHNUM}:%{VERSION}-%{RELEASE}\n' "$2") || return 1
	printf '%s\n' "$have" | grep -qxF -e "$3"
}

# apply: dnf does not check the signature of a file unless it is told to
apply() {
	has=$(rpm -qp --nosignature --qf '%{NAME}\n' "$1")
	versions=$(rpm -qp --nosignature --qf '%{VERSION}\n%{VERSION}-%{RELEASE}\n%{EPOCHNUM}:%{VERSION}-%{RELEASE}\n' "$1")
	if [ "$has" != "$2" ] || ! printf '%s\n' "$versions" | grep -qxF -e "$3"; then
		sr_fail "the file has $has $(printf '%s\n' "$versions" | sed -n 2p), and not $2 $3" precondition
	fi
	dnf -q -y --setopt=localpkg_gpgcheck=1 install "$1"
	check "$@" || dnf -q -y --setopt=localpkg_gpgcheck=1 downgrade "$1"
}
