# check: slapd serves TLS with the certificate in $1, and ldaps://.
cfg() { ldapsearch -Q -LLL -Y EXTERNAL -H ldapi:/// -b cn=config -s base "$1" 2>/dev/null; }

check() {
	cfg olcTLSCertificateFile | grep -q "$1/server.crt" &&
		grep -q '^SLAPD_SERVICES="ldap:/// ldaps:/// ldapi:///"' /etc/default/slapd &&
		ss -ltn | grep -q ':636 '
}

apply() {
	ldapmodify -Q -Y EXTERNAL -H ldapi:/// >/dev/null <<LDIF
dn: cn=config
changetype: modify
replace: olcTLSCACertificateFile
olcTLSCACertificateFile: $1/ca.crt
-
replace: olcTLSCertificateFile
olcTLSCertificateFile: $1/server.crt
-
replace: olcTLSCertificateKeyFile
olcTLSCertificateKeyFile: $1/server.key
LDIF
	sed -i 's|^SLAPD_SERVICES=.*|SLAPD_SERVICES="ldap:/// ldaps:/// ldapi:///"|' /etc/default/slapd
	systemctl restart slapd
	sleep 1
}
