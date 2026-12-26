# check: the realm $2 has the LDAP federation $3, with every setting of CONFIG,
# and its stored password works. apply: make the realm or the federation if
# they are missing, or set what differs. Through the administration API of
# this host at $1, as admin with the password in ADMIN; BIND is the password of
# the federation's account.
#
# No password or token is an argument of a command. -k: the connection does not
# leave the host, and the certificate names what clients use.

# login URL: a token of admin, in $token
login() {
	token="$(printf %s "$ADMIN" | curl -fsSk -d grant_type=password -d client_id=admin-cli -d username=admin \
		--data-urlencode password@- "$1/realms/master/protocol/openid-connect/token" | jq -r .access_token)"
}

# api METHOD URL [BODY]: a request with the token
api() {
	{
		printf 'header = "Authorization: Bearer %s"\n' "$token"
		[ $# -lt 3 ] || printf 'header = "Content-Type: application/json"\ndata-binary = "@/dev/fd/3"\n'
	} | curl -fsSk -K - -X "$1" "$2" 3<<BODY
${3:-}
BODY
}

# found URL REALM NAME: the federation, or nothing
found() {
	api GET "$1/admin/realms/$2/components?type=org.keycloak.storage.UserStorageProvider" |
		jq -c --arg name "$3" 'map(select(.name == $name and .providerId == "ldap"))[0] // empty'
}

check() {
	login "$1" 2>/dev/null && [ -n "$token" ] || return 1
	old="$(found "$@" 2>/dev/null)" && [ -n "$old" ] || return 1
	printf %s "$old" | jq -e '.config as $c | env.CONFIG | fromjson | to_entries | all($c[.key] == .value)' >/dev/null || return 1
	# the API never shows the password: Keycloak tries the one it has
	api POST "$1/admin/realms/$2/testLDAPConnection" "$(printf %s "$old" | jq -c '(.config | map_values(.[0])) as $c | {
		action: "testAuthentication", componentId: .id, connectionUrl: $c.connectionUrl, bindDn: $c.bindDn, bindCredential: "**********",
		useTruststoreSpi: $c.useTruststoreSpi, connectionTimeout: $c.connectionTimeout, authType: $c.authType, startTls: "false"}')" >/dev/null 2>&1
}

apply() {
	login "$1"
	api GET "$1/admin/realms" | jq -e --arg realm "$2" 'any(.realm == $realm)' >/dev/null ||
		api POST "$1/admin/realms" "$(jq -nc --arg realm "$2" '{realm: $realm, enabled: true}')"
	old="$(found "$@")"
	if [ -n "$old" ]; then
		api PUT "$1/admin/realms/$2/components/$(printf %s "$old" | jq -r .id)" \
			"$(printf %s "$old" | jq -c '.config += (env.CONFIG | fromjson) + {bindCredential: [env.BIND]}')"
	else
		id="$(api GET "$1/admin/realms/$2" | jq -r .id)"
		api POST "$1/admin/realms/$2/components" "$(jq -nc --arg name "$3" --arg realm "$id" '{name: $name, parentId: $realm,
			providerId: "ldap", providerType: "org.keycloak.storage.UserStorageProvider",
			config: ((env.CONFIG | fromjson) + {priority: ["0"], cachePolicy: ["DEFAULT"], bindCredential: [env.BIND]})}')"
	fi
}
