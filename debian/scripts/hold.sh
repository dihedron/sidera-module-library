# hold.sh hold|unhold PACKAGE...: whether apt may change the packages

# held NAME: apt-mark leaves out the architecture of the host
held() { printf '%s\n' "$holds" | grep -qxF -e "${1%":$own"}"; }

# check: whether all are held, or none is
check() {
	want=$1
	shift
	holds=$(apt-mark showhold)
	own=$(dpkg --print-architecture)
	for name; do
		if held "$name"; then is=hold; else is=unhold; fi
		[ "$is" = "$want" ] || return 1
	done
}

# apply: apt-mark cannot let a package go that apt does not know any more, such as
# when its repository is gone; dpkg can
apply() {
	if [ "$1" = hold ]; then
		apt-mark "$@"
		return
	fi
	shift
	holds=$(apt-mark showhold)
	own=$(dpkg --print-architecture)
	for name; do
		held "$name" || continue
		case $(dpkg-query -W -f '${db:Status-Status}' "$name" 2>/dev/null) in
		installed) printf '%s install\n' "$name" ;;
		*) printf '%s deinstall\n' "$name" ;;
		esac | dpkg --set-selections
	done
}
