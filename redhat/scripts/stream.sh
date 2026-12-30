# stream.sh NAME STREAM SWITCH: the stream of a dnf module that packages come from.
# Without a STREAM none is chosen.

# chosen NAME: the stream that is on, as dnf keeps it
chosen() {
	file=/etc/dnf/modules.d/$1.module
	[ ! -f "$file" ] || ! grep -qx 'state *= *enabled' "$file" || sed -n 's/^stream *= *//p' "$file"
}

check() { [ "$(chosen "$1")" = "$2" ]; }

apply() {
	now=$(chosen "$1")
	if [ -z "$2" ]; then
		dnf -q -y module reset "$1"
	elif [ -z "$now" ]; then
		dnf -q -y module enable "$1:$2"
	elif [ "$3" = yes ]; then
		dnf -q -y module switch-to "$1:$2"
	else
		sr_fail "the stream $now of $1 is on: switch = True changes to $2, with the packages that are installed" precondition
	fi
}
