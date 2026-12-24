# check: slapd is installed, preseeded with the admin's password (ADMIN),
# the domain ($1) and the organization ($2).
check() {
	command -v slapd >/dev/null
}

apply() {
	debconf-set-selections <<EOD
slapd slapd/password1 password $ADMIN
slapd slapd/password2 password $ADMIN
slapd slapd/domain string $1
slapd shared/organization string $2
slapd slapd/no_configuration boolean false
slapd slapd/purge_database boolean true
EOD
	export DEBIAN_FRONTEND=noninteractive NEEDRESTART_SUSPEND=1
	apt-get update -q >/dev/null
	apt-get install -y -q slapd ldap-utils >/dev/null
}
