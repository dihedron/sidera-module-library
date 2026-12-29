# Whether Patroni will take a certificate on this host: prints why not. $1 is the
# PEM of the CA, $2 that of the certificate. From Python 3.13 on, a CA must say
# what its key is for (keyUsage), and a certificate which CA signed it.
command -v python3 >/dev/null && command -v openssl >/dev/null || exit 0
! python3 -c 'import sys; sys.exit(sys.version_info >= (3, 13))' || exit 0
d=$(mktemp -d)
trap 'rm -rf "$d"' EXIT
printf '%s\n' "$1" >"$d/ca"
printf '%s\n' "$2" >"$d/cert"
openssl verify -x509_strict -CAfile "$d/ca" "$d/cert" 2>&1 | sed -n '/^error [0-9]* at [0-9]* depth lookup: */ { s///p; q; }'
