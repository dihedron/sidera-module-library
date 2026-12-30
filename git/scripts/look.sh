# look.sh DEST TOOL...: the commit that is checked out in DEST, or "none"; "root" if
# only root can make DEST, or "ok"; and those of the tools that are missing
dest=$1
shift
[ "$(id -u)" != 0 ] || sr_fail "Git does not run as root: name the account that the files belong to" precondition
cd /
commit=
if sr_have git && [ -d "$dest/.git" ]; then
	commit=$(git -C "$dest" rev-parse -q --verify HEAD 2>/dev/null) || commit=
fi
above=${dest%/*}
if [ -e "$dest" ] || [ -w "${above:-/}" ]; then how=ok; else how=root; fi
missing=
for tool; do sr_have "$tool" || missing="$missing $tool"; done
printf '%s %s%s\n' "${commit:-none}" "$how" "$missing"
