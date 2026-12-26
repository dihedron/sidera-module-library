# check: the base entry $1 is there, and cn=admin,$1 binds with the password in
# ADMIN. apply: add the entries of BASE that are missing, as root of this host,
# and set the password, which slapd hashes.
dn="cn=admin,$1"
has() { ldapsearch -Q -Y EXTERNAL -H ldapi:/// -b "$1" -s base dn >/dev/null 2>&1; }

check() {
	has "$1" && has "$dn" || return 1
	printf %s "$ADMIN" | ldapwhoami -x -H ldapi:/// -D "$dn" -y /dev/stdin >/dev/null 2>&1
}

apply() {
	has "$1" || printf '%s\n' "$BASE" | ldapadd -Q -Y EXTERNAL -H ldapi:/// >/dev/null
	has "$dn" || printf '%s\n' "$ENTRY" | ldapadd -Q -Y EXTERNAL -H ldapi:/// >/dev/null
	printf %s "$ADMIN" | ldappasswd -Q -Y EXTERNAL -H ldapi:/// -T /dev/stdin "$dn" >/dev/null
}
