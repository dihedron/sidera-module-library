# check: the first entry of the LDIF in LDIF exists; the entries are added
# once, as root of this host, whom slapd.conf makes the administrator.
first() { printf '%s\n' "$LDIF" | sed -n 's/^dn: //p' | head -n 1; }

check() {
	ldapsearch -Q -Y EXTERNAL -H ldapi:/// -b "$(first)" -s base >/dev/null 2>&1
}

apply() {
	printf '%s\n' "$LDIF" | ldapadd -Q -Y EXTERNAL -H ldapi:/// >/dev/null
}
