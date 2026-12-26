# The entryUUID of the entry $2 in the database of the configuration $1, also
# when slapd is stopped; nothing if there is no such entry.
slapcat -f "$1" -H "ldap:///$2??base" | sed -n 's/^entryUUID: //p'
