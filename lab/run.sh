#!/bin/sh
# The library's lab (README.md): LXD virtual machines that iam, openbao and
# patroni are applied to for real, with sidera and its LXD plugin.
#
#   lab/run.sh up       the machines, .state/fleet.star, the keys, the passwords
#   lab/run.sh apply    patroni, openbao (init, then open) and iam
#   lab/run.sh verify   verify.star: every service answers, over TLS; and
#                       vault/verify.star: a secret read back through vault:
#   lab/run.sh again    apply again: no operation may change anything
#   lab/run.sh down     destroy the lab and .state
#
# SIDERA names the sidera to use (default: sidera on the PATH). The courses of
# the modules run from the library's root, as a project would; the lab's own
# (up, down, verify) run here, where sidera.lock pins the LXD plugin; vault/ is
# a project of its own, which pins the vault plugin.
set -eu

lab="$(cd "$(dirname "$0")" && pwd)"
root="$(dirname "$lab")"
state="$lab/.state"
SIDERA="${SIDERA:-sidera}"
PROJECT=sidera-modules-lab
SHARES=5 THRESHOLD=3

die() {
	echo "lab: $*" >&2
	exit 1
}

# hosts: NAME=ADDRESS for each host of the fleet
hosts() { sed -n 's/^host("\([^"]*\)", address = "\([^"]*\)".*/\1=\2/p' "$state/fleet.star"; }

# The passwords of the lab, made once: the second apply must see the same.
secrets() {
	[ -f "$state/secrets.env" ] || {
		umask 077
		for v in PG_PASSWORD REPL_PASSWORD LDAP_ADMIN KC_ADMIN KV_VALUE; do
			printf '%s=%s\n' "$v" "$(head -c 24 /dev/urandom | base64 | tr -d '/+=')"
		done >"$state/secrets.env"
	}
	set -a
	# shellcheck disable=SC1091
	. "$state/secrets.env"
	set +a
}

# agent COMMAND...: COMMAND with the lab's key in an ssh-agent of its own
# (the library's root has no sidera.yaml to name it)
agent() {
	# shellcheck disable=SC2016 # expanded by the inner sh
	ssh-agent sh -c 'ssh-add -q "$0" && exec "$@"' "$state/id_ed25519" "$@"
}

# module ARGS: sidera course apply ARGS from the library's root
module() {
	(cd "$root" && agent "$SIDERA" course apply -o plain -f lab/.state/fleet.star "$@")
}

# The key shares, decrypted by their "holders": the lab's own GnuPG home.
shares() {
	i=0
	while [ "$i" -lt "$THRESHOLD" ]; do
		k="$(jq -r ".unseal_keys_b64[$i]" "$state/openbao-init.json" | base64 -d | GNUPGHOME="$state/gnupg" gpg -dq)"
		export "K$((i + 1))=$k"
		i=$((i + 1))
	done
	BAO_TOKEN="$(jq -r .root_token "$state/openbao-init.json" | base64 -d | GNUPGHOME="$state/gnupg" gpg -dq)"
	export BAO_TOKEN
}

apply() {
	module "$@" -p hosts=group:db -p tls=lab/.state/pki -p postgres_password=env:PG_PASSWORD \
		-p replicator_password=env:REPL_PASSWORD patroni/site.star
	module "$@" -p hosts=group:bao -p tls=lab/.state/pki -p pgp_keys=lab/.state/pgp -p shares=$SHARES \
		-p threshold=$THRESHOLD -p init=lab/.state/openbao-init.json openbao/site.star
	shares
	module "$@" -p hosts=group:bao -p tls=lab/.state/pki -p 'unseal_keys=["env:K1", "env:K2", "env:K3"]' openbao/site.star:open
	module "$@" -p ldap=host:ldap1 -p keycloak=host:kc1 -p tls=lab/.state/pki -p domain=example.org \
		-p ldap_admin_password=env:LDAP_ADMIN -p keycloak_admin_password=env:KC_ADMIN iam/site.star
}

case "${1:-}" in
up)
	for t in lxc jq openssl gpg ssh-agent ssh-keygen "$SIDERA"; do
		command -v "$t" >/dev/null || die "$t not found"
	done
	mkdir -p "$state"
	chmod 700 "$state"
	[ -f "$state/id_ed25519" ] || ssh-keygen -q -t ed25519 -N '' -C "$PROJECT" -f "$state/id_ed25519"
	(cd "$lab" && "$SIDERA" course apply -o plain up.star)
	# shellcheck disable=SC2046 # one argument per host
	sh "$lab/pki.sh" "$state/pki" $(hosts)
	sh "$lab/pgp.sh" "$state/gnupg" "$state/pgp" "$SHARES"
	secrets
	;;
apply)
	secrets
	apply
	;;
again)
	# --detailed-exitcode: 2 when something changed
	secrets
	apply --detailed-exitcode
	;;
verify)
	secrets
	shares
	(cd "$lab" && agent "$SIDERA" course apply -o plain -f .state/fleet.star -p postgres_password=env:PG_PASSWORD \
		-p ldap_admin_password=env:LDAP_ADMIN -p keycloak_admin_password=env:KC_ADMIN -p bao_token=env:BAO_TOKEN verify.star)
	(cd "$lab/vault" && agent "$SIDERA" course apply -o plain -f ../.state/fleet.star -p bao_token=env:BAO_TOKEN \
		-p value=env:KV_VALUE verify.star)
	;;
down)
	(cd "$lab" && "$SIDERA" course apply -o plain down.star -p destroy="$PROJECT")
	rm -rf "$state"
	;;
*)
	sed -n '2,17s/^# \{0,1\}//p' "$0"
	exit 2
	;;
esac
