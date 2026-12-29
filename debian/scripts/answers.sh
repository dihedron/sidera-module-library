# answers.sh PACKAGE COUNT: answers for debconf, in $ANSWERS, as arguments are for
# all to see. Each is a line: PACKAGE QUESTION TYPE VALUE.
export DEBIAN_FRONTEND=noninteractive

# check: whether the package is installed, or debconf has all the answers
check() {
	[ "$(printf '%s\n' "$ANSWERS" | wc -l)" -eq "$2" ] || sr_fail "an answer has more than one line" invalid_argument
	[ "$(dpkg-query -W -f '${db:Status-Status}' "$1" 2>/dev/null)" != installed ] || return 0
	printf '%s\n' "$ANSWERS" | while IFS= read -r line; do
		line=${line#* }
		has=$(echo "GET ${line%% *}" | debconf-communicate "$1" 2>/dev/null) || exit 1
		[ "$has" = "0 ${line#* * }" ] || exit 1
	done
}

apply() { printf '%s\n' "$ANSWERS" | debconf-set-selections; }
