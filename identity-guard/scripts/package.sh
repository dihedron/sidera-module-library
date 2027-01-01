# package.sh FILE: installs the package in FILE, also over a newer one
export DEBIAN_FRONTEND=noninteractive

check() {
	case $1 in
	*.deb) [ "$(dpkg-query -W -f '${db:Status-Status} ${Version}' identity-guard 2>/dev/null)" = "installed $(dpkg-deb -f "$1" Version)" ] ;;
	*) [ "$(rpm -q --qf '%{VERSION}-%{RELEASE}' identity-guard)" = "$(rpm -q --qf '%{VERSION}-%{RELEASE}' -p "$1" 2>/dev/null)" ] ;;
	esac
}

apply() {
	case $1 in
	*.deb) apt-get -y -q -o DPkg::Lock::Timeout=120 --allow-downgrades install -- "$1" ;;
	*) rpm -U --oldpackage "$1" ;;
	esac
}
