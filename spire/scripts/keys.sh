# keys.sh: the public keys that the discovery provider of this host serves, asked
# for as a store of secrets does: NAME PORT CA
printf 'GET /keys HTTP/1.0\r\nHost: %s\r\n\r\n' "$1" |
	openssl s_client -quiet -no_ign_eof -connect "127.0.0.1:$2" -servername "$1" -verify_hostname "$1" -verify_return_error -CAfile "$3" 2>&1 |
	grep '"kid"'
