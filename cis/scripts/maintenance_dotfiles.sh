# Nobody else writes or reads the dot files of a user, and not even the group
# reads the history of the shell.

homes() { awk -F: '$3 >= 1000 && $3 < 65534 { print $6 }' /etc/passwd; }

# wrong: the files with a mode that allows more.
wrong() {
	homes | while IFS= read -r d; do
		find "$d" -maxdepth 1 -type f -name '.*' \( -perm /0137 -o -name .bash_history -perm /0077 \)
	done
}

check() {
	[ -z "$(wrong)" ]
}

apply() {
	wrong | while IFS= read -r f; do
		case $f in
		*/.bash_history) chmod u-x,go-rwx "$f" ;;
		*) chmod u-x,g-wx,o-rwx "$f" ;;
		esac
	done
}
