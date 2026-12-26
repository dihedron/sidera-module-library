# alice changes her own password from OLD to NEW, in the directory of the host
# $1, of base $2, with the CA $3.
umask 077
new="$(mktemp)"
trap 'rm -f "$new"' EXIT
printf %s "$NEW" >"$new"
printf %s "$OLD" | LDAPTLS_CACERT="$3" ldappasswd -H "ldaps://$1" -x -D "uid=alice,ou=people,$2" -y /dev/stdin -T "$new" >/dev/null
