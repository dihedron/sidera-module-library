# check: systemd runs the unit $1 from /etc. apply: read the units again.
# A unit of a package that systemd has loaded hides a new one of the same name
# in /etc, and systemd does not say that it needs a reload.
check() {
	[ "$(systemctl show -p FragmentPath -- "$1")" = "FragmentPath=/etc/systemd/system/$1.service" ]
}

apply() {
	systemctl daemon-reload
}
