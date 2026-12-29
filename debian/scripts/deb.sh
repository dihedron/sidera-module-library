# deb.sh FILE PACKAGE VERSION: installs a file, with what it depends on
export DEBIAN_FRONTEND=noninteractive

check() { [ "$(dpkg-query -W -f '${db:Status-Status} ${Version}' "$2" 2>/dev/null)" = "installed $3" ]; }

get() {
	apt-get -y -q -o Dpkg::Options::=--force-confold -o DPkg::Lock::Timeout=120 --allow-downgrades install -- "$1"
}

# apply: the lists may be old or missing, so it tries once more with new ones
apply() {
	has="$(dpkg-deb -f "$1" Package) $(dpkg-deb -f "$1" Version)"
	[ "$has" = "$2 $3" ] || sr_fail "the file has $has, and not $2 $3" precondition
	get "$1" || {
		apt-get -q -o DPkg::Lock::Timeout=120 update
		get "$1"
	}
}
