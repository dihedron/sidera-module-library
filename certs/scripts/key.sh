# key.sh: the private key of a certificate. KEY OWNER GROUP MODE

# check: whether the key is there; one that is there is never replaced
check() { [ -s "$1" ]; }

# apply: makes it, readable by root only until it has its owner and its mode
apply() {
	umask 077
	openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out "$1.new"
	chown "$2:$3" "$1.new"
	chmod "$4" "$1.new"
	mv "$1.new" "$1"
}
