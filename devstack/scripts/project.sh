# check: the application credential sidera of the user $3, with the secret CRED,
# opens the project $3. apply: makes the project, its user with the password
# USER_PASSWORD, and the credential; $4 gets its ID. Through Keystone at $1, whose CA
# is the file $2, as admin with the password ADMIN.
#
# No password or token is an argument of a command.

# api METHOD PATH [BODY]: a request with $token
api() {
	{
		printf 'header = "X-Auth-Token: %s"\n' "$token"
		[ $# -lt 3 ] || printf 'header = "Content-Type: application/json"\ndata-binary = "@/dev/fd/3"\n'
	} | curl -fsS --cacert "$ca" -K - -X "$1" "$url$2" 3<<BODY
${3:-}
BODY
}

# token BODY: a new token, or nothing
token() {
	printf %s "$1" | curl -fsS --cacert "$ca" -H 'Content-Type: application/json' -d @- -D - -o /dev/null "$url/auth/tokens" |
		tr -d '\r' | sed -n 's/^[Xx]-[Ss]ubject-[Tt]oken: //p'
}

# as USER VARIABLE PROJECT: the body that signs in with the password in VARIABLE
as() {
	jq -nc --arg user "$1" --arg var "$2" --arg project "$3" '{auth: {
		identity: {methods: ["password"], password: {user: {name: $user, domain: {id: "default"}, password: env[$var]}}},
		scope: {project: {name: $project, domain: {id: "default"}}}}}'
}

check() {
	url=$1 ca=$2
	[ -s "$4" ] || return 1
	token=$(token "$(jq -nc --rawfile id "$4" '{auth: {identity: {methods: ["application_credential"],
		application_credential: {id: ($id | rtrimstr("\n")), secret: env.CRED}}}}')" 2>/dev/null)
	[ -n "$token" ]
}

apply() {
	url=$1 ca=$2
	token=$(token "$(as admin ADMIN admin)")
	[ -n "$token" ] || { echo "Keystone at $url refuses admin" >&2; return 1; }
	project=$(api GET "/projects?domain_id=default&name=$3" | jq -r '.projects[0].id // empty')
	[ -n "$project" ] || project=$(api POST /projects "$(jq -nc --arg n "$3" '{project: {name: $n, domain_id: "default"}}')" | jq -r .project.id)
	user=$(api GET "/users?domain_id=default&name=$3" | jq -r '.users[0].id // empty')
	if [ -n "$user" ]; then
		api PATCH "/users/$user" "$(jq -nc '{user: {password: env.USER_PASSWORD}}')" >/dev/null
	else
		user=$(api POST /users "$(jq -nc --arg n "$3" '{user: {name: $n, domain_id: "default", password: env.USER_PASSWORD}}')" | jq -r .user.id)
	fi
	role=$(api GET '/roles?name=member' | jq -r '.roles[0].id')
	api PUT "/projects/$project/users/$user/roles/$role" >/dev/null
	# a credential belongs to its user, who alone can make it
	token=$(token "$(as "$3" USER_PASSWORD "$3")")
	old=$(api GET "/users/$user/application_credentials?name=sidera" | jq -r '.application_credentials[0].id // empty')
	[ -z "$old" ] || api DELETE "/users/$user/application_credentials/$old"
	api POST "/users/$user/application_credentials" "$(jq -nc '{application_credential: {name: "sidera", secret: env.CRED}}')" |
		jq -r .application_credential.id >"$4"
}
