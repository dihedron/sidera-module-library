# Logs in to Keycloak as $4 with the password in PW, in the realm $2 with the
# client $3, at the address $1, whatever id.modules.lab resolves to; and proves
# at the address $5 that the session is known there. Prints "in", or the error.
url="https://id.modules.lab:8443/realms/$2/protocol/openid-connect/token"

got="$(printf %s "$PW" | curl -sS --cacert /etc/keycloak/ca.crt --connect-to "::$1:8443" -d client_id="$3" \
	-d grant_type=password -d username="$4" --data-urlencode password@- "$url")"
refresh="$(printf %s "$got" | sed -n 's/.*"refresh_token":"\([^"]*\)".*/\1/p')"
[ -n "$refresh" ] || { printf '%s\n' "$got" && exit 0; }
printf %s "$refresh" | curl -sS --cacert /etc/keycloak/ca.crt --connect-to "::$5:8443" -d client_id="$3" \
	-d grant_type=refresh_token --data-urlencode refresh_token@- "$url" | sed 's/.*"access_token".*/in/'
