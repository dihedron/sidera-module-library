# other.sh: prints "other" if the file $1 has a CA with another key than the
# PEM $2. A CA that was renewed has the same key, and another text.
[ -s "$1" ] || exit 0
key() { openssl x509 -noout -pubkey; }
if command -v openssl >/dev/null 2>&1; then
	[ "$(key <"$1")" = "$(printf '%s\n' "$2" | key)" ] || echo other
else
	[ "$(cat "$1")" = "$(printf '%s\n' "$2")" ] || echo other
fi
