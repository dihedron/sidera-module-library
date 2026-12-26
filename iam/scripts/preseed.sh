# check: slapd is installed, or its package is told to make no directory of
# its own: the module makes the configuration.
check() {
	[ -x /usr/sbin/slapd ] || debconf-show slapd 2>/dev/null | grep -q 'slapd/no_configuration: true'
}

apply() {
	echo 'slapd slapd/no_configuration boolean true' | debconf-set-selections
}
