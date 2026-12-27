# password.sh: refuses a directory in which $PW is not the password of $1

# check: whether it is, or there is no such account to ask yet
check() {
	ldapsearch -Q -Y EXTERNAL -H ldapi:/// -b "$1" -s base dn >/dev/null 2>&1 || return 0
	printf %s "$PW" | ldapwhoami -x -H ldapi:/// -D "$1" -y /dev/stdin >/dev/null 2>&1
}

# apply: nothing can be done about it here
apply() {
	echo "the directory has another password for $1 than the one in the project: give it, or put back the file" >&2
	exit 1
}
