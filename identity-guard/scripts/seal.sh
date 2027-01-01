# seal.sh PROGRAM: seals it with fs-verity. lsattr shows V for a file that is sealed.

check() { lsattr -d "$1" 2>/dev/null | cut -d ' ' -f 1 | grep -q V; }

apply() { identity-guard process seal "$1"; }
