# check: the first entry of the LDIF in LDIF exists; the entries are added
# once, as cn=admin of the base $1 with the password in ADMIN.
first() { printf '%s\n' "$LDIF" | sed -n 's/^dn: //p' | head -n 1; }

check() {
	ldapsearch -Q -Y EXTERNAL -H ldapi:/// -b "$(first)" -s base >/dev/null 2>&1
}

apply() {
	pw=$(mktemp)
	trap 'rm -f "$pw"' EXIT
	printf %s "$ADMIN" >"$pw"
	printf '%s\n' "$LDIF" | ldapadd -x -H ldapi:/// -D "cn=admin,$1" -y "$pw" >/dev/null
}
