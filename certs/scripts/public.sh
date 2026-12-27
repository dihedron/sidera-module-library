# public.sh: the public half of the private key $1; nothing without one
[ ! -s "$1" ] || openssl pkey -in "$1" -pubout
