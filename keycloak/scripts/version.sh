# version.sh: the release of Keycloak on the host, or nothing. After an upgrade
# that broke off, the release may be in the old place still.
for d in /opt/keycloak /opt/keycloak.old; do
	if [ -f "$d/version.txt" ]; then
		sed -n 's/^Keycloak - Version //p' "$d/version.txt"
		break
	fi
done
