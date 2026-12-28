# check: Glance has the public image $3 with the SHA-256 $5. apply: downloads it
# from $4, compares the checksum, and gives it to Glance. At the address $1, whose CA
# is the file $2, as admin with the password ADMIN.
#
# No password or token is an argument of a command.

# header: the option of curl that sends $token, on its standard input
header() { printf 'header = "X-Auth-Token: %s"\n' "$token"; }

login() {
	token=$(jq -nc '{auth: {identity: {methods: ["password"], password: {user: {name: "admin", domain: {id: "default"}, password: env.ADMIN}}},
		scope: {project: {name: "admin", domain: {id: "default"}}}}}' |
		curl -fsS --cacert "$2" -H 'Content-Type: application/json' -d @- -D - -o /dev/null "https://$1/identity/v3/auth/tokens" |
		tr -d '\r' | sed -n 's/^[Xx]-[Ss]ubject-[Tt]oken: //p')
	[ -n "$token" ] || { echo "Keystone refuses admin" >&2; return 1; }
}

# images: those of the name $3, as ID STATUS SHA256
images() {
	header | curl -fsS --cacert "$2" -K - "https://$1/image/v2/images?name=$3" |
		jq -r '.images[] | "\(.id) \(.status) \(.sidera_sha256 // "none")"'
}

check() {
	login "$@" 2>/dev/null || return 1
	images "$@" 2>/dev/null | grep -q " active $5\$"
}

apply() {
	login "$@"
	have=$(images "$@")
	# one of an interrupted run has the checksum and is not active
	if printf '%s\n' "$have" | grep -v " $5\$" | grep -q .; then
		echo "Glance has another image $3: give this one another name" >&2
		return 1
	fi
	file=$(mktemp /var/tmp/image.XXXXXXXXXX)
	trap 'rm -f -- "$file"' EXIT
	curl -fsSL --proto =https -o "$file" -- "$4"
	printf '%s  %s\n' "$5" "$file" | sha256sum -c - >/dev/null || { echo "$4 has another SHA-256" >&2; return 1; }
	printf '%s\n' "$have" | while read -r id _; do
		[ -z "$id" ] || header | curl -fsS --cacert "$2" -K - -X DELETE "https://$1/image/v2/images/$id"
	done
	body=$(jq -nc --arg name "$3" --arg sum "$5" '{name: $name, disk_format: "qcow2", container_format: "bare", visibility: "public", sidera_sha256: $sum}')
	id=$(header | curl -fsS --cacert "$2" -K - -H 'Content-Type: application/json' -d "$body" "https://$1/image/v2/images" | jq -r .id)
	# no Expect: uWSGI behind Apache waits for the data until it gives up
	header | curl -fsS --cacert "$2" -K - -H 'Expect:' -H 'Content-Type: application/octet-stream' -T "$file" "https://$1/image/v2/images/$id/file"
}
