#!/bin/sh
# Makes the throwaway PGP keys of the lab's OpenBao in a GnuPG home of its own:
# one for the root token and one for each key share, without passphrases,
# exported as DIR/root.b64 and DIR/share-1.b64 to DIR/share-N.b64, the form
# that openbao/install.star reads. Kept when they exist.
#
#   pgp.sh GNUPGHOME DIR N
set -eu

GNUPGHOME="$1" dir="$2" n="$3"
export GNUPGHOME
mkdir -p "$GNUPGHOME" "$dir"
chmod 700 "$GNUPGHOME" "$dir"
i=0
for k in root $(seq -f 'share-%g' 1 "$n"); do
	i=$((i + 1))
	[ -f "$dir/$k.b64" ] && continue
	gpg --batch --quiet --pinentry-mode loopback --passphrase '' \
		--quick-gen-key "lab $k <$k@modules.lab>" rsa3072 encr never
	gpg --batch --export "$k@modules.lab" | base64 -w0 >"$dir/$k.b64"
done
