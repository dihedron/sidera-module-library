# Nobody else reads the hidden directories of a user, and not even the group
# reads .ssh.

# homes: of the users that can log in.
homes() {
	awk -F: 'NR == FNR { shell[$1] = 1; next } $7 in shell && $7 !~ /\/(nologin|false)$/ && $6 != "/" { print $6 }' /etc/shells /etc/passwd
}

# wrong: the directories with a mode that allows more.
wrong() {
	homes | while IFS= read -r d; do
		[ -d "$d" ] || continue
		find "$d" -xdev -mindepth 1 -type d -name '.*' \( -perm /0027 -o -name .ssh -perm /0077 \)
	done
}

check() {
	[ -z "$(wrong)" ]
}

apply() {
	wrong | while IFS= read -r d; do
		case $d in
		*/.ssh) chmod go-rwx "$d" ;;
		*) chmod g-w,o-rwx "$d" ;;
		esac
	done
}
