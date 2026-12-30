# rule.sh try|keep FILE: the rule $TEXT is in FILE, or without TEXT, there is no FILE.
# "try" puts it there and has the host undo that in a minute. "keep" stops the undo:
# that it runs as root at all shows that sidera can still become it.
step=$1 file=$2
undo=${file%/*}/.${file##*/}.undo # neither sudo nor doas reads such a name

is() {
	if [ -z "$TEXT" ]; then
		[ ! -e "$file" ] && [ ! -L "$file" ]
		return
	fi
	[ -f "$file" ] && [ ! -L "$file" ] || return 1
	case $(sr_stat "$file") in "440 0 0 "*) ;; *) return 1 ;; esac
	[ "$(cat "$file")" = "$TEXT" ]
}

check() {
	is && { [ "$step" = try ] || [ ! -e "$undo" ]; }
}

# back: the rule as it was, unless the change was kept
back() {
	if [ -s "$undo" ]; then
		mv -f -- "$undo" "$file"
	elif [ -e "$undo" ]; then
		rm -f -- "$file" "$undo"
	fi
}

# judge: what visudo says of all the rules, where sudo is still installed; doas has
# nothing like it for all of its own
judge() {
	case $file in
	/etc/sudoers.d/*) [ ! -f /etc/sudoers ] || visudo -c 2>&1 ;;
	esac
}

apply() {
	if [ "$step" = keep ]; then
		is && [ -e "$undo" ] || sr_fail "the rule was undone, as sidera needed more than a minute to become root again" precondition
		rm -f -- "$undo"
		return
	fi
	said=$(judge) || sr_fail "the rules of this host have a mistake already: $said" precondition
	if [ -f "$file" ]; then
		cp -p -- "$file" "$undo"
	else
		(umask 077 && : >"$undo")
	fi
	(
		trap '' HUP # sent when sudo closes its terminal
		sleep 60
		back
	) </dev/null >/dev/null 2>&1 3>&- &
	if [ -n "$TEXT" ]; then
		printf '%s\n' "$TEXT" | sr_write_atomic "$file" 0440 0:0
	else
		rm -f -- "$file"
	fi
	if ! said=$(judge); then
		back
		sr_fail "the host refuses the rule, and nothing was changed: $said" invalid_argument
	fi
}
