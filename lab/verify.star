"""Checks the services that run.sh applied, from the hosts, with queries only:
Patroni's leader and two streaming standbys, a login over TLS, and the same order
of text on every member; OpenBao
unsealed, with one active member and three Raft peers; an LDAP bind over
ldaps://, with the same people on every host; Keycloak's members in one cluster,
and a person of the directory logged in on each; Kafka's records, read back from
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
    three = [h for h in ctx.fleet.select("group:identity")]
    names = [h.name for h in ctx.fleet.select("group:iam")] if "iam" in ctx.fleet.groups else []
    ldaps = {}
    for hosts in [three] + ([[ctx.fleet.host("iam4")]] if "iam4" in names else []):
        # alice is added to one host, and the others know her
        cmd.ensure(hosts[0], args = at_ldap(hosts[0], p), secret_env = {"ALICE": secret(p.alice_password)}, _become = True, src = "alice.sh")
        for h in hosts:
            ldaps[h.name] = retry(lambda: ldap(h, p), attempts = 10, delay = "1s")
    members = three + ([ctx.fleet.host("iam5")] if "iam5" in names else [])
    for i, h in enumerate(members):
        # her session is known to another member too
        keycloak(h, three[i - 1] if h in three else h, p)
    return {"ldap": ldaps, "keycloak": [h.name for h in members], "members": one_cluster(ctx, len(three))}

def one_cluster(ctx, n):
    """The members of Keycloak's cluster as they stand in its database: one
    coordinator, or they do not see each other."""
    db = [h for h in ctx.fleet.select("group:db")][0]
    def seen():
        got = cmd.query(db, script = "psql -XAt -d keycloak -c 'select count(*), count(*) filter (where coord) from jgroups_ping'", _become = "postgres").out.stdout.strip()
        if got != "%d|1" % n:
            fail("keycloak: members and coordinators: %s, not %d|1" % (got, n))
        return n
    return retry(seen, attempts = 20, delay = "3s")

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
def at_ldap(h, p):
    """The address, the base and the CA of the directory on h."""
    ca = [d + "/tls/ca.crt" for d in ["/etc/ldap", "/etc/openldap", "/usr/local/etc/openldap"] if file.stat(h, path = d + "/tls/ca.crt", _become = True).out.exists][0]
    return [h.address, ",".join(["dc=" + part for part in p.domain.split(".")]), ca]

def ldap(h, p):
    args = at_ldap(h, p)
    who = [cmd.sh(h, script = 'printf %s "$PW" | LDAPTLS_CACERT="$3" ldapwhoami -H "ldaps://$1" -x -D "$4,$2" -y /dev/stdin',
                  args = args + [dn], secret_env = {"PW": secret(ref)}, _become = True).out.stdout.strip()
           for dn, ref in [("cn=admin", p.ldap_admin_password), ("uid=alice,ou=people", p.alice_password)]]
    ous = cmd.query(h, script = 'LDAPTLS_CACERT="$3" ldapsearch -LLL -H "ldaps://$1" -x -b "$2" -s one "(objectClass=organizationalUnit)" ou',
                    args = args, _become = True).out.stdout
    # nobody reads a password, and strangers read no more than names
    seen = cmd.query(h, script = 'LDAPTLS_CACERT="$3" ldapsearch -LLL -H "ldaps://$1" -x -b "$2" userPassword', args = args, _become = True).out.stdout
    if "userPassword:" in seen:
        fail("%s: passwords can be read" % h.name)
    # but for root's right to read any file, which slapd tries and does without
    denied = cmd.query(h, script = """dmesg | awk '/avc: +denied|apparmor="DENIED"/ && /slapd|java/ && !/capname="dac_/'""", _become = True).out.stdout
    if denied:
        fail("%s: denied: %s" % (h.name, denied))
    return {"whoami": who, "ous": sorted([l.split(": ")[1] for l in ous.splitlines() if l.startswith("ou: ")])}

def keycloak(h, other, p):
    logs_in(h, h, secret(p.keycloak_admin_password), realm = "master", client = "admin-cli", user = "admin")
    return logs_in(h, other, secret(p.alice_password))

def logs_in(h, other, password, ok = True, realm = "people", client = "lab", user = "alice"):
    """Logs user in on h, and goes on with the session on the host other."""
    got = cmd.sh(h, src = "login.sh", args = [h.address, realm, client, user, other.address], secret_env = {"PW": password}, _become = True).out.stdout.strip()
    if ok and got != "in":
        fail("keycloak: %s: %s cannot log in: %s" % (h.name, user, got))
    return got

def ready(h):
    cmd.query(h, script = "curl -fsk https://127.0.0.1:9000/health/ready | grep -q UP")
