# password.sh: refuses a member whose settings, $1, have another password than $PW

# check: whether the password is in the settings, or there are none yet
check() { [ ! -f "$1" ] || printf 'password: %s\n' "$PW" | grep -qFf - "$1"; }

# apply: nothing can be done about it here
apply() {
	echo "the cluster has other passwords than the ones in the project: give them, or put back the files" >&2
	exit 1
}
