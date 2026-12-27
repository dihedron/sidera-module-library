# release.sh: replaces the release in /opt/keycloak by $1, from its archive $2.
# Keycloak must be stopped. What is not of the release moves over: the embedded
# database, the providers and the themes.
home=/opt/keycloak old=/opt/keycloak.old new=/opt/keycloak.new

# check: whether the release is in place, and nothing is left in the old one
check() { [ ! -e "$old" ] && grep -qxF "Keycloak - Version $1" "$home/version.txt"; }

# apply: goes on where a run broke off. The old directory is deleted last, and only
# once all that must stay has left it.
apply() {
	if [ ! -e "$old" ] || [ ! -e "$home" ]; then
		rm -rf "$new"
		mkdir -m 0755 "$new"
		tar -xzf "$2" -C "$new"
		chown -R keycloak:keycloak "$new/keycloak-$1"
		[ -e "$old" ] || mv "$home" "$old"
		mv "$new/keycloak-$1" "$home"
	fi
	for d in data providers themes; do
		if [ -e "$old/$d" ]; then
			rm -rf "${home:?}/$d"
			mv "$old/$d" "$home/$d"
		fi
	done
	rm -rf "$old" "$new"
}
