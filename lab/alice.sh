# check: alice binds with the password in ALICE. apply: add alice to the
# directory of the host $1, of base $2, with the CA $3, as cn=admin.
check() {
	printf %s "$ALICE" | LDAPTLS_CACERT="$3" ldapwhoami -H "ldaps://$1" -x -D "uid=alice,ou=people,$2" -y /dev/stdin >/dev/null 2>&1
}

apply() {
	ldapadd -Q -Y EXTERNAL -H ldapi:/// >/dev/null <<LDIF
dn: uid=alice,ou=people,$2
objectClass: inetOrgPerson
uid: alice
cn: Alice
givenName: Alice
sn: Example
mail: alice@example.org
userPassword: $ALICE
LDIF
}
