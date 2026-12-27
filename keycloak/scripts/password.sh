# password.sh: refuses a host whose settings, $1, have another admin password than $PW

# check: whether the password is in the settings, or there are none yet
check() { [ ! -f "$1" ] || printf 'KC_BOOTSTRAP_ADMIN_PASSWORD=%s\n' "$PW" | grep -qxFf - "$1"; }

# apply: nothing can be done about it here
apply() {
	echo "Keycloak was made with another admin password than the one in the project: give it, or put back the file" >&2
	exit 1
}
