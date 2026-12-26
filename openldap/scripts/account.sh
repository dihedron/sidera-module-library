# check: the account $1 binds with the password in PW. apply: add its entry if
# it is missing, as root of this host, and set the password, which slapd
# hashes.
cn="${1%%,*}"
cn="${cn#cn=}"

check() {
	printf %s "$PW" | ldapwhoami -x -H ldapi:/// -D "$1" -y /dev/stdin >/dev/null 2>&1
}

apply() {
	ldapsearch -Q -Y EXTERNAL -H ldapi:/// -b "$1" -s base dn >/dev/null 2>&1 || ldapadd -Q -Y EXTERNAL -H ldapi:/// >/dev/null <<LDIF
dn: $1
objectClass: organizationalRole
objectClass: simpleSecurityObject
cn: $cn
userPassword: {SSHA}none
LDIF
	printf %s "$PW" | ldappasswd -Q -Y EXTERNAL -H ldapi:/// -T /dev/stdin "$1" >/dev/null
}
