# look.sh rule|none NAME COMMAND...: "old FILE" for each file that the rule NAME has
# already and, for "rule", what this host has for rules, "sudo" or "doas". It refuses a
# host with neither, and a COMMAND that somebody else than root can change: whoever can,
# becomes root with it.
want=$1 name=$2
shift 2

for path; do
	# the command as if it were a directory, so that the file itself is judged too,
	# and all that a symbolic link leads through
	if ! (sr_trusted_parent "$path/x") >/dev/null 2>&1 3>&1; then
		sr_fail "$path: somebody else than root can change it or a directory above it, and would be root with this rule" precondition
	fi
done

if [ "$want" = none ]; then
	:
elif sr_have sudo && [ -d /etc/sudoers.d ] && grep -q '^[@#]includedir[[:space:]]*/etc/sudoers\.d' /etc/sudoers; then
	echo sudo
elif sr_have doas && [ -d /etc/doas.d ]; then
	echo doas
else
	sr_fail "neither sudo nor doas is here with a directory for rules: install one with pkg.package" precondition
fi
for file in "/etc/sudoers.d/sidera-$name" "/etc/doas.d/sidera-$name.conf"; do
	if [ -e "$file" ] || [ -L "$file" ]; then echo "old $file"; fi
done
