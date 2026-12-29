# expiry.sh FILE: until when the public keys of FILE can sign, in seconds since 1970,
# and what the time is now: "UNTIL NOW". UNTIL is "never" when one of them has no
# end, and "unknown" when the file has none that this understands. It reads the
# packets of OpenPGP itself (RFC 9580), as a host may have no gpg.
[ -f "$1" ] || { echo unknown 0; exit; } # in a simulation it may not be there yet
sed -n '/^-----BEGIN PGP PUBLIC KEY BLOCK/,/^-----END/p' "$1" |
	awk '/^-----BEGIN/ { body = 0; next } /^-----END/ { next } !body { if ($0 ~ /^[ \t\r]*$/) body = 1; next } /^=/ { next } { print }' |
	while IFS= read -r line; do
		# each line of base64 alone, as a file may hold several blocks
		printf '%s\n' "$line" | base64 -d
	done | od -An -v -tu1 | awk -v now="$(date +%s)" '
	{ for (i = 1; i <= NF; i++) b[n++] = $i }

	function number(at, len,    v) { for (v = 0; len > 0; len--) v = v * 256 + b[at++]; return v }

	# subpackets of a signature: its time, the life that it gives the key, its flags
	function subpackets(at, end,    len, type) {
		while (at < end) {
			len = b[at++]
			if (len == 255) { len = number(at, 4); at += 4 }
			else if (len >= 192) len = (len - 192) * 256 + b[at++] + 192
			if (len < 1) return
			type = b[at] % 128
			if (type == 2) made = number(at + 1, 4)
			if (type == 9) life = number(at + 1, 4)
			if (type == 27) flags = b[at + 1]
			at += len
		}
	}

	# the key that ends here: the best that its parts can do
	function finish(    i, until) {
		for (i = 0; i <= parts; i++) {
			if (!signs[i]) continue
			until = ends[i]
			if (ends[0] && (!until || ends[0] < until)) until = ends[0]
			if (!until) never = 1
			else if (until > best) best = until
			any = 1
		}
	}

	END {
		parts = -1
		for (at = 0; at < n; at = next_at) {
			if (b[at] < 128) break
			if (b[at] >= 192) {
				tag = b[at++] - 192
				len = b[at++]
				if (len == 255) { len = number(at, 4); at += 4 }
				else if (len >= 224) break
				else if (len >= 192) len = (len - 192) * 256 + b[at++] + 192
			} else {
				tag = int((b[at] - 128) / 4)
				size = b[at++] % 4
				if (size == 3) break
				size = size == 0 ? 1 : size == 1 ? 2 : 4
				len = number(at, size); at += size
			}
			next_at = at + len
			if (tag == 6) { finish(); parts = -1; for (i in signs) delete signs[i]; for (i in ends) delete ends[i]; for (i in newest) delete newest[i] }
			if (tag == 6 || tag == 14) {
				part = ++parts
				born[part] = b[at] == 4 ? number(at + 1, 4) : 0
			}
			# signatures of the owner about the key or a part of it, version 4: the newest counts
			if (tag == 2 && b[at] == 4 && (b[at + 1] >= 16 && b[at + 1] <= 19 || b[at + 1] == 31 || b[at + 1] == 24) && parts >= 0 && born[part]) {
				made = life = 0; flags = -1
				hashed = number(at + 4, 2)
				subpackets(at + 6, at + 6 + hashed)
				if (made >= newest[part]) {
					newest[part] = made
					ends[part] = life ? born[part] + life : 0
					signs[part] = flags < 0 ? part == 0 : int(flags / 2) % 2
				}
			}
		}
		finish()
		print (never ? "never" : any ? best : "unknown"), now
	}'
