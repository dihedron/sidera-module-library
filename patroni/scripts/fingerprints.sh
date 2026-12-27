# The fingerprint of each key in $1, a public key as text; not of its subkeys.
printf '%s\n' "$1" | gpg --show-keys --with-colons | awk -F: '$1 == "pub" { p = 1 } $1 == "fpr" && p { print $10; p = 0 }'
