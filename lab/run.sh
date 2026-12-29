#!/bin/sh
# The library's lab (README.md): LXD virtual machines that the modules of
# services are applied to for real, with sidera and its LXD plugin.
#
#   lab/run.sh up       the machines, .state/fleet.star, the keys, the passwords
#   lab/run.sh apply    patroni, etcd, openbao (init, then open), kafka and iam
#   lab/run.sh verify   verify.star: every service answers, over TLS; and
#                       vault/verify.star: a secret read back through vault:
#   lab/run.sh again    apply again: no operation may change anything
#   lab/run.sh failover the drills of openbao, etcd, patroni, kafka and iam: each cluster
#                       loses its leader and takes it back, then every host
#                       restarts; apply unseals openbao after it
#   lab/run.sh down     destroy the lab and .state
#
# LAB_GROUPS names the groups of machines to build and to test, separated by
# spaces: db (Patroni on three systems), iam (which needs db), bao (OpenBao, etcd and Kafka, one host
# of each system) and el (Patroni, OpenBao and Kafka on Rocky Linux). Default:
# all of them. Two more take the machines of sidera's BSD lab (its
# test/lab/bsd/lab.sh up), whose state directory LAB_BSD names: bsd (OpenBao on
# FreeBSD, OpenBSD and NetBSD) and mix (the same three with Rocky Linux and
# Alpine; and etcd and Kafka on these two and FreeBSD).
# bid, with db, is OpenLDAP and Keycloak on Rocky Linux, FreeBSD and OpenBSD:
# give the two BSDs 2 GiB of memory. Run one of the two at a time, and lab.sh reset between them.
#
# SIDERA names the sidera to use (default: sidera on the PATH). The courses of
# the modules run from the library's root, as a project would; the lab's own
# run here, where sidera.lock pins the LXD plugin, but up and down, which take
# the module lxd-nodes, in .state/nodes; vault/ is a project of its own, which
# pins the vault plugin.
set -eu

lab="$(cd "$(dirname "$0")" && pwd)"
root="$(dirname "$lab")"
state="$lab/.state"
SIDERA="${SIDERA:-sidera}"
PROJECT=sidera-modules-lab
LEG=10.244.0.51 # of freebsd, on the network of the other machines
SHARES=5 THRESHOLD=3
LAB_GROUPS="${LAB_GROUPS:-db iam bao el}"
OPENBAO="bao el bsd mix" # the groups with an OpenBao cluster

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
		{
			for v in PG_PASSWORD REPL_PASSWORD LDAP_ADMIN LDAP_REPLICATOR KC_ADMIN KC_LDAP KC_DB_PASSWORD KV_VALUE ALICE ALICE_NEW; do
				printf '%s=%s\n' "$v" "$(head -c 24 /dev/urandom | base64 | tr -d '/+=')"
			done
			printf 'KAFKA_ID=%s\n' "$(head -c 16 /dev/urandom | base64 | tr +/ -_ | tr -d =)"
		} >"$state/secrets.env"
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
	ssh-agent sh -c 'ssh-add -q "$0" && { [ ! -f "$0.bsd" ] || ssh-add -q "$0.bsd"; } && exec "$@"' "$state/id_ed25519" "$@"
}

# module ARGS: sidera course apply ARGS from the library's root
module() {
	(cd "$root" && agent "$SIDERA" course apply -o plain -f lab/.state/fleet.star "$@")
}

has() { case " $LAB_GROUPS " in *" $1 "*) return 0 ;; esac; return 1; }

# identity: OpenLDAP and Keycloak are among the groups
identity() { has iam || has bid; }

# any CLUSTER: a group of LAB_GROUPS, or free
any() { if [ "$1" = free ]; then free; else has "$1"; fi; }

# only: LAB_GROUPS as a list parameter, without bsd, whose machines LXD's
# plugin does not make; selinux adds no machine of its own
only() { printf '%s' "$LAB_GROUPS" | jq -Rc 'split(" ") | map(select(. != "" and . != "bsd"))'; }

# nodes COURSE ARGS: a course of the lab's machines, up.star or down.star, in a
# project of its own with the module lxd-nodes and what it loads, as a project has one root
nodes() {
	mkdir -p "$state/nodes"
	rm -rf "${state:?}/nodes/lxd-nodes" "${state:?}/nodes/platform"
	cp -R "$root/lxd-nodes" "$root/platform" "$lab/up.star" "$lab/down.star" "$lab/machines.star" "$lab/sidera.lock" "$state/nodes/"
	(cd "$state/nodes" && "$SIDERA" course apply -o plain "$@")
}

# bsds GROUP: the machines of sidera's BSD lab join the fleet
bsds() {
	[ -f "${LAB_BSD:-}/fleet.star" ] || die "LAB_BSD must name the state directory of sidera's test/lab/bsd, with its machines up"
	(umask 077 && cp "$LAB_BSD/id_ed25519" "$state/id_ed25519.bsd")
	set -- "$1" "$([ "$1" = bid ] && echo identity || echo free)" "$([ "$1" = bid ] && echo '\(freebsd\|openbsd\)' || echo freebsd)"
	for g in "$1" "$2"; do
		grep -q "^group(\"$g\")" "$state/fleet.star" || printf 'group("%s")\n' "$g" >>"$state/fleet.star"
	done
	sed "/^host(\"$3/s/, user = /, groups = [\"$1\", \"$2\"]&/; /groups/!s/, user = /, groups = [\"$1\"]&/" "$LAB_BSD/fleet.star" >>"$state/fleet.star"
	[ "$1" != mix ] || leg
}

# leg: a second network card for freebsd, on the network of mix1 and mix2. The
# two networks reach each other through NAT, and etcd refuses a member that
# comes from another address than its certificate's.
leg() {
	bsd="lxc --project ${LAB_BSD_NAME:-sidera-bsd} config device"
	$bsd get freebsd eth1 network </dev/null >/dev/null 2>&1 ||
		$bsd add freebsd eth1 nic network=sr-modlab ipv4.address="$LEG" </dev/null
	ssh -n -i "$state/id_ed25519.bsd" -o IdentitiesOnly=yes -o UserKnownHostsFile="$LAB_BSD/known_hosts" "deploy@$(sed -n 's/^host("freebsd", address = "\([0-9.]*\)".*/\1/p' "$LAB_BSD/fleet.star")" \
		"for i in 1 2 3 4 5 6 7 8 9; do ifconfig vtnet1 >/dev/null 2>&1 && break; sleep 1; done
		doas sysrc ifconfig_vtnet1='inet $LEG/24' && doas ifconfig vtnet1 inet $LEG/24"
	sed -i "/^host(\"freebsd\"/s/address = \"[0-9.]*\"/address = \"$LEG\"/" "$state/fleet.star"
}

# free: an etcd and a Kafka cluster can have FreeBSD members: its one machine
# with mix1 and mix2, or three machines of it in LAB_BSD
free() { ! has bid && [ "$(grep -c '^host.*"free"' "$state/fleet.star")" = 3 ]; }

# shares CLUSTER: its key shares, decrypted by their "holders": the lab's own
# GnuPG home.
shares() {
	i=0
	while [ "$i" -lt "$THRESHOLD" ]; do
		k="$(jq -r ".unseal_keys_b64[$i]" "$state/$1-init.json" | base64 -d | GNUPGHOME="$state/gnupg" gpg -dq)"
		export "K$((i + 1))=$k"
		i=$((i + 1))
	done
	BAO_TOKEN="$(jq -r .root_token "$state/$1-init.json" | base64 -d | GNUPGHOME="$state/gnupg" gpg -dq)"
	export BAO_TOKEN
}

# openbao CLUSTER ARGS: the cluster on the hosts of the group CLUSTER
openbao() {
	c=$1
	shift
	module "$@" -p "hosts=group:$c" -p tls=lab/.state/pki -p pgp_keys=lab/.state/pgp -p shares=$SHARES \
		-p threshold=$THRESHOLD -p "init=lab/.state/$c-init.json" openbao/install.star
	shares "$c"
	module "$@" -p "hosts=group:$c" -p tls=lab/.state/pki -p 'unseal_keys=["env:K1", "env:K2", "env:K3"]' openbao/install.star:open
}

# patroni CLUSTER ARGS: the cluster on the hosts of the group CLUSTER
patroni() {
	c=$1
	shift
	module "$@" -p "hosts=group:$c" -p tls=lab/.state/pki -p postgres_password=env:PG_PASSWORD \
		-p replicator_password=env:REPL_PASSWORD patroni/install.star
}

# kafka CLUSTER ARGS: the cluster on the hosts of the group CLUSTER
kafka() {
	c=$1
	shift
	module "$@" -p "hosts=group:$c" -p tls=lab/.state/pki -p cluster_id="$KAFKA_ID" -p heap=512m \
		-p version=4.4.0 -p sha256=5d46df16e8dbd228fed83c3e6fc4306916cf3d9156184a7fc2462e9ad9711a7d kafka/install.star
}

# etcd CLUSTER ARGS: the cluster on the hosts of the group CLUSTER
etcd() {
	c=$1
	shift
	module "$@" -p "hosts=group:$c" -p tls=lab/.state/pki etcd/install.star
}

# iam ARGS: OpenLDAP and Keycloak as clusters on three systems, with the
# PostgreSQL of the group db; and one host of each, in the same realm. The BSDs
# are on another network of LXD, whose NAT gives them the address of the router.
iam() {
	set -- "$@" -p ldap_admin_password=env:LDAP_ADMIN -p ldap_replicator_password=env:LDAP_REPLICATOR \
		-p keycloak_admin_password=env:KC_ADMIN -p federation_password=env:KC_LDAP -p db_password=env:KC_DB_PASSWORD \
		-p postgres_password=env:PG_PASSWORD -p pg_replicator_password=env:REPL_PASSWORD
	module "$@" -p ldap=group:identity -p keycloak=group:identity -p db=group:db -p keycloak_url=https://id.modules.lab:8443 \
		-p realm=people -p realm_export=lab/files/people.json -p epel=true -p tls=lab/.state/pki -p domain=example.org \
		-p "db_clients=$(if has bid; then echo '["10.244.0.1/32"]'; else echo '[]'; fi)" iam/install.star
	! has iam || module "$@" -p ldap=host:iam4 -p keycloak=host:iam5 -p keycloak_url=https://id.modules.lab:8443 \
		-p realm=people -p realm_export=lab/files/people.json -p tls=lab/.state/pki -p domain=example.org iam/install.star
}

apply() {
	# iam makes the cluster of db, and lets Keycloak in
	! has db || has iam || has bid || patroni db "$@"
	! has el || patroni el "$@"
	! has bao || etcd bao "$@"
	! has bao || openbao bao "$@"
	for c in el bsd mix; do ! has "$c" || openbao "$c" "$@"; done
	! free || etcd free "$@"
	! free || kafka free "$@"
	! has bao || kafka bao "$@"
	! has el || kafka el "$@"
	! identity || iam "$@"
}

case "${1:-}" in
up)
	for t in lxc jq openssl gpg ssh-agent ssh-keygen "$SIDERA"; do
		command -v "$t" >/dev/null || die "$t not found"
	done
	! { has bao || has el; } || lxc --project default image info sidera-rocky10 </dev/null >/dev/null 2>&1 ||
		die "no LXD image sidera-rocky10: make it with test/lab/rocky10.sh of sidera"
	mkdir -p "$state"
	chmod 700 "$state"
	[ -f "$state/id_ed25519" ] || ssh-keygen -q -t ed25519 -N '' -C "$PROJECT" -f "$state/id_ed25519"
	! identity || has db || die "iam and bid need the group db, whose PostgreSQL they use"
	! has bid || ! { has iam || has bsd || has mix; } || die "bid takes the names or the machines of iam, bsd and mix: run it with db only"
	! has bsd || ! has mix || die "bsd and mix take the same machines: one at a time"
	if [ "$(only)" = "[]" ]; then
		: >"$state/fleet.star"
	else
		nodes -p "only=$(only)" -p "key=$state/id_ed25519.pub" up.star
		cp "$state/nodes/fleet.star" "$state/fleet.star"
	fi
	for c in bsd mix bid; do ! has "$c" || bsds "$c"; done
	! has bid || (cd "$lab" && agent "$SIDERA" course apply -o plain -f .state/fleet.star x11.star)
	! grep -q '^group("selinux")' "$state/fleet.star" || (cd "$lab" && agent "$SIDERA" course apply -o plain -f .state/fleet.star prepare.star)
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
	for c in $OPENBAO; do
		! has "$c" || {
			shares "$c"
			(cd "$lab" && agent "$SIDERA" course apply -o plain -f .state/fleet.star -p "hosts=group:$c" \
				-p bao_token=env:BAO_TOKEN verify.star:openbao_only)
		}
	done
	for c in bao el free; do
		! any "$c" || (cd "$lab" && agent "$SIDERA" course apply -o plain -f .state/fleet.star -p "hosts=group:$c" verify.star:kafka_only)
	done
	! has bao || {
		shares bao
		(cd "$lab/vault" && agent "$SIDERA" course apply -o plain -f ../.state/fleet.star -p bao_token=env:BAO_TOKEN \
			-p value=env:KV_VALUE verify.star)
	}
	for c in bao db el free; do
		! any "$c" || (cd "$lab" && agent "$SIDERA" course apply -o plain -f .state/fleet.star -p "hosts=group:$c" verify.star:etcd_only)
	done
	for c in db el; do
		! has "$c" || (cd "$lab" && agent "$SIDERA" course apply -o plain -f .state/fleet.star -p "hosts=group:$c" \
			-p postgres_password=env:PG_PASSWORD verify.star:patroni_only)
	done
	! identity || (cd "$lab" && agent "$SIDERA" course apply -o plain -f .state/fleet.star \
		-p ldap_admin_password=env:LDAP_ADMIN -p keycloak_admin_password=env:KC_ADMIN \
		-p alice_password=env:ALICE verify.star:iam_only)
	;;
failover)
	secrets
	# openbao first: the restarts of the others seal it again
	for c in $OPENBAO; do
		! has "$c" || {
			shares "$c"
			module -p "hosts=group:$c" -p 'unseal_keys=["env:K1", "env:K2", "env:K3"]' openbao/drill.star
		}
	done
	# PostgreSQL's leader stays while etcd changes its own
	for c in bao db el free; do
		! any "$c" || module -p "hosts=group:$c" etcd/drill.star
	done
	for c in db el; do
		! has "$c" || module -p "hosts=group:$c" patroni/drill.star
	done
	for c in bao el free; do
		! any "$c" || module -p "hosts=group:$c" kafka/drill.star
	done
	! identity || {
		for down in $(if has bid; then echo freebsd openbsd; else echo iam1; fi); do
			(cd "$lab" && agent "$SIDERA" course apply -o plain -f .state/fleet.star -p "down=$down" -p alice_password=env:ALICE \
				-p new_password=env:ALICE_NEW drill.star)
		done
		# another password for Keycloak's account in the directory, and back
		(KC_LDAP="$KC_LDAP-2" && export KC_LDAP && iam && iam --detailed-exitcode)
		iam
	}
	;;
down)
	# the leg of freebsd holds the network
	! grep -q "^host(\"freebsd\", address = \"$LEG\"" "$state/fleet.star" 2>/dev/null ||
		lxc --project "${LAB_BSD_NAME:-sidera-bsd}" config device remove freebsd eth1 </dev/null
	# bsd alone has none of LXD's machines
	projects=$(lxc project list --format json </dev/null | jq -r '.[].name')
	! printf '%s\n' "$projects" | grep -qxF "$PROJECT" || nodes down.star -p destroy="$PROJECT"
	rm -rf "$state"
	;;
*)
	sed -n '2,29s/^# \{0,1\}//p' "$0"
	exit 2
	;;
esac
