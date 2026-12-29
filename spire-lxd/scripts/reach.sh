# reach.sh: the SHA-256 of the certificate of the server at $1, HOST:PORT;
# nothing if none answers
printf '' | openssl s_client -connect "$1" 2>/dev/null | openssl x509 -noout -fingerprint -sha256 2>/dev/null || true
