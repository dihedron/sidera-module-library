"""Checks the services that run.sh applied, from the hosts, with queries only:
Patroni's leader and two streaming standbys, a login over TLS, and the same order
of text on every member; OpenBao
unsealed, with one active member and three Raft peers; an LDAP bind over
ldaps://; Keycloak's issuer and an admin token over https; Kafka's records, read back from
every member, and nobody let in without a certificate."""

load("@op//cmd", "cmd")
load("@op//file", "file")

REQUIRES = requires(sidera = "[0.13.0,)")

# each tool runs on some hosts only: optional, so no host is probed for all
TOOLS = tools(optional = ["bao", "curl", "dmesg", "etcdctl", "grep", "kafka-console-consumer.sh", "kafka-console-producer.sh", "kafka-topics.sh", "ldapadd", "ldapsearch", "ldapwhoami", "patronictl", "psql", "sort"])

PARAMS = params(
    domain = param.string(default = "example.org"),
    hosts = param.string(default = "group:bao", doc = "the OpenBao or Patroni cluster to check"),
    postgres_password = param.string(default = "", doc = "the reference of the secret, such as env:NAME"),
    ldap_admin_password = param.string(default = "", doc = "the reference of the secret, such as env:NAME"),
    keycloak_admin_password = param.string(default = "", doc = "the reference of the secret, such as env:NAME"),
    alice_password = param.string(default = "", doc = "the reference of the secret, such as env:NAME"),
    bao_token = param.string(default = "", doc = "the reference of the secret, such as env:NAME"),
)

# an entry for each service: run.sh runs those of the groups it built
def patroni_only(ctx):
    return patroni([h for h in ctx.fleet.select(ctx.params.hosts)], ctx.params)

def openbao_only(ctx):
    # Raft makes a new member a voter once it has been stable for a while
    return retry(lambda: openbao([h for h in ctx.fleet.select(ctx.params.hosts)], ctx.params), attempts = 20, delay = "3s")

def iam_only(ctx):
    p = ctx.params
    hosts = [h for h in ctx.fleet.select("group:iam")]
    ldaps = {h.name: ldap(h, p) for h in hosts}
    return {"ldap": ldaps, "keycloak": {h.name: keycloak(h, p) for h in hosts if h.name != "iam4"}}

def etcd_only(ctx):
    return etcd([h for h in ctx.fleet.select(ctx.params.hosts)])

def kafka_only(ctx):
    return kafka([h for h in ctx.fleet.select(ctx.params.hosts)])

def patroni(hosts, p):
    out = cmd.query(hosts[0], script = "patronictl -c /etc/patroni/pg.yml list -f json", _become = "postgres").out.stdout
    members = json.decode(out)
    leader = [m["Member"] for m in members if m["Role"] == "Leader" and m["State"] == "running"]
    streaming = [m["Member"] for m in members if m["Role"] != "Leader" and m["State"] == "streaming"]
    if len(leader) != 1 or len(streaming) != len(hosts) - 1:
        fail("patroni: %s" % out)
    address = [h.address for h in hosts if h.name == leader[0]][0]
    # from another member: TLS, the CA's check of the leader's name, SCRAM
    other = [h for h in hosts if h.name != leader[0]][0]
    tls = cmd.sh(other, script = 'psql "host=$1 user=postgres dbname=postgres sslmode=verify-full sslrootcert=/etc/patroni/tls/ca.crt" -Atc "select version, cipher from pg_stat_ssl where pid = pg_backend_pid()"',
                    args = [address], secret_env = {"PGPASSWORD": secret(p.postgres_password)}, _become = "postgres").out.stdout.strip()
    # the texts sort alike on every member, by the index and without it, and no
    # index is out of order: the leader makes the table
    lead = [h for h in hosts if h.name == leader[0]][0]
    want = cmd.sh(lead, src = "sorting.sh", args = ["make"], _become = "postgres").out.stdout.split("\n")
    if want[0] != want[1] or want[2] != "t" or want[3] != "b C.UTF-8":
        fail("patroni: %s: sorting: %s" % (lead.name, want))
    for h in others(hosts, lead):
        retry(lambda: sorted_as(h, want), attempts = 10, delay = "1s")
    for h in hosts:
        denied = cmd.query(h, script = """dmesg | awk '/avc: +denied/ && /etcd|postgres|patroni|python/'""", _become = True).out.stdout
        if denied:
            fail("%s: SELinux denied: %s" % (h.name, denied))
    return {"leader": leader[0], "streaming": streaming, "tls": tls, "sorting": want[0]}

def others(hosts, h):
    return [o for o in hosts if o.name != h.name]

def sorted_as(h, want):
    got = cmd.query(h, src = "sorting.sh", _become = "postgres").out.stdout.split("\n")
    if got != want:
        fail("patroni: %s sorts otherwise: %s, not %s" % (h.name, got, want))

def etcd(hosts):
    # every member answers those with a certificate, and nobody else, nor in
    # the clear
    def check(h):
        cmd.query(h, src = "etcd.sh", args = [h.address], _become = "etcd")
        denied = cmd.query(h, script = """dmesg | awk '/avc: +denied/ && /etcd/'""", _become = True).out.stdout
        if denied:
            fail("%s: SELinux denied: %s" % (h.name, denied))

    join([spawn(check, h) for h in hosts])
    return {"answers": [h.name for h in hosts]}

def kafka(hosts):
    at = lambda h: h.address + ":9092"
    cmd.sh(hosts[0], src = "kafka.sh", args = ["send", at(hosts[0]), "lab"], _become = "kafka")

    # every host reads what the first one wrote, with each compression, and lets
    # in nobody without a certificate
    def check(h):
        # a slow disk of the lab can move the controller while a consumer joins
        retry(lambda: read_back(h, at(h)), attempts = 5, delay = "2s")
        cmd.sh(h, src = "kafka.sh", args = ["strangers", at(h)], _become = "kafka")
        denied = cmd.query(h, script = """dmesg | awk '/avc: +denied/ && /java|kafka/'""", _become = True).out.stdout
        if denied:
            fail("%s: SELinux denied: %s" % (h.name, denied))

    join([spawn(check, h) for h in hosts])
    return {"read by": [h.name for h in hosts]}

def read_back(h, server):
    got = cmd.sh(h, src = "kafka.sh", args = ["read", server, "lab"], _become = "kafka").out.stdout.splitlines()
    if got != ["%s é 中" % z for z in ["gzip", "lz4", "none", "snappy", "zstd"]]:
        fail("kafka: %s reads %s" % (h.name, got))

def openbao(hosts, p):
    active = []
    for h in hosts:
        st = json.decode(cmd.query(h, script = "BAO_ADDR=https://127.0.0.1:8200 BAO_CACERT=/opt/openbao/tls/ca.crt bao status -format=json", ok_codes = [0, 2]).out.stdout)
        if not st["initialized"] or st["sealed"]:
            fail("openbao: %s: %s" % (h.name, st))
        if st.get("is_self"):
            active.append(h)
    if len(active) != 1:
        fail("openbao: %d active members" % len(active))
    peers = json.decode(cmd.sh(active[0], script = "BAO_ADDR=https://127.0.0.1:8200 BAO_CACERT=/opt/openbao/tls/ca.crt bao operator raft list-peers -format=json",
                                  secret_env = {"BAO_TOKEN": secret(p.bao_token)}).out.stdout)
    voters = [s["node_id"] for s in peers["data"]["config"]["servers"] if s["voter"]]
    if len(voters) != len(hosts):
        fail("openbao: voters %s" % voters)
    for h in hosts:
        # SELinux's denials, where it is on; the kernel logs them without auditd
        denied = cmd.query(h, script = """dmesg | awk '/avc: +denied/ && /comm="(bao|sh|\\(bao\\))"/'""", _become = True).out.stdout
        if denied:
            fail("%s: SELinux denied: %s" % (h.name, denied))
    return {"active": active[0].name, "voters": voters}

# the CAs are in directories of root and the service's group: root reads them
def ldap(h, p):
    ca = [d + "/tls/ca.crt" for d in ["/etc/ldap", "/etc/openldap"] if file.stat(h, path = d + "/tls/ca.crt", _become = True).out.exists][0]
    base = ",".join(["dc=" + part for part in p.domain.split(".")])
    args = [h.address, base, ca]
    env = {"PW": secret(p.ldap_admin_password), "ALICE": secret(p.alice_password)}
    who = cmd.sh(h, script = 'printf %s "$PW" | LDAPTLS_CACERT="$3" ldapwhoami -H "ldaps://$1" -x -D "cn=admin,$2" -y /dev/stdin',
                 args = args, secret_env = env, _become = True).out.stdout.strip()
    # a person, with the password in the clear in the request: slapd hashes it
    cmd.ensure(h, args = args, secret_env = env, _become = True, src = "alice.sh")
    ous = cmd.query(h, script = 'LDAPTLS_CACERT="$3" ldapsearch -LLL -H "ldaps://$1" -x -b "$2" -s one "(objectClass=organizationalUnit)" ou',
                    args = args, _become = True).out.stdout
    # but for root's right to read any file, which slapd tries and does without
    denied = cmd.query(h, script = """dmesg | awk '/avc: +denied|apparmor="DENIED"/ && /slapd|java/ && !/capname="dac_/'""", _become = True).out.stdout
    if denied:
        fail("%s: denied: %s" % (h.name, denied))
    return {"whoami": who, "ous": sorted([l.split(": ")[1] for l in ous.splitlines() if l.startswith("ou: ")])}

def keycloak(h, p):
    url = "https://%s:8443" % h.address
    issuer = json.decode(cmd.query(h, script = 'curl -fsS --cacert /etc/keycloak/ca.crt "$1/realms/master/.well-known/openid-configuration"', args = [url], _become = True).out.stdout)["issuer"]
    token = cmd.sh(h, script = 'printf %s "$PW" | curl -fsS --cacert /etc/keycloak/ca.crt -d grant_type=password -d client_id=admin-cli -d username=admin --data-urlencode password@- "$1/realms/master/protocol/openid-connect/token" | grep -c access_token',
                      args = [url], secret_env = {"PW": secret(p.keycloak_admin_password)}, _become = True).out.stdout.strip()
    if token != "1":
        fail("keycloak: no admin token")
    # alice is in the OpenLDAP of another host
    alice = cmd.sh(h, script = 'printf %s "$PW" | curl -sS --cacert /etc/keycloak/ca.crt -d grant_type=password -d client_id=lab -d username=alice --data-urlencode password@- "$1/realms/people/protocol/openid-connect/token"',
                   args = [url], secret_env = {"PW": secret(p.alice_password)}, _become = True, _name = "log alice in").out.stdout
    if "access_token" not in alice:
        fail("keycloak: %s: alice cannot log in: %s" % (h.name, alice))
    return {"issuer": issuer, "admin_token": True, "alice": True}
