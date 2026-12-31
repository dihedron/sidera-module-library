# keys.sh: the public keys that the discovery provider of this host serves, asked
# for as a store of secrets does: NAME PORT CA
# -quiet waits for the answer after the end of the input; HTTP/1.0 has the
# provider close the connection after it.
printf 'GET /keys HTTP/1.0\r\nHost: %s\r\n\r\n' "$1" |
	openssl s_client -quiet -connect "127.0.0.1:$2" -servername "$1" -verify_hostname "$1" -verify_return_error -CAfile "$3" 2>&1 |
	grep '"kid"'
