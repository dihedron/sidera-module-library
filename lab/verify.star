"""Checks the services that run.sh applied, from the hosts, with queries only:
Patroni's leader and two streaming standbys, and a login over TLS; OpenBao
unsealed, with one active member and three Raft peers; an LDAP bind over
ldaps://; Keycloak's issuer and an admin token over https."""

load("@op//cmd", "cmd")

# each tool runs on some hosts only: optional, so no host is probed for all
TOOLS = tools(optional = ["bao", "curl", "dmesg", "grep", "ldapsearch", "ldapwhoami", "patronictl", "psql"])

PARAMS = params(
    domain = param.string(default = "example.org"),
    hosts = param.string(default = "group:bao", doc = "the OpenBao cluster to check"),
    postgres_password = param.string(default = "", doc = "the reference of the secret, such as env:NAME"),
    ldap_admin_password = param.string(default = "", doc = "the reference of the secret, such as env:NAME"),
    keycloak_admin_password = param.string(default = "", doc = "the reference of the secret, such as env:NAME"),
    bao_token = param.string(default = "", doc = "the reference of the secret, such as env:NAME"),
)

# an entry for each service: run.sh runs those of the groups it built
def patroni_only(ctx):
    return patroni([h for h in ctx.fleet.select("group:db")], ctx.params)

def openbao_only(ctx):
    # Raft makes a new member a voter once it has been stable for a while
    return retry(lambda: openbao([h for h in ctx.fleet.select(ctx.params.hosts)], ctx.params), attempts = 20, delay = "3s")

def iam_only(ctx):
    return {
        "ldap": ldap([h for h in ctx.fleet.select("host:ldap1")][0], ctx.params),
        "keycloak": keycloak([h for h in ctx.fleet.select("host:kc1")][0], ctx.params),
    }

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
    return {"leader": leader[0], "streaming": streaming, "tls": tls}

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
    base = ",".join(["dc=" + part for part in p.domain.split(".")])
    who = cmd.sh(h, script = 'printf %s "$PW" | LDAPTLS_CACERT=/etc/ldap/tls/ca.crt ldapwhoami -H "ldaps://$1" -x -D "cn=admin,$2" -y /dev/stdin',
                    args = [h.address, base], secret_env = {"PW": secret(p.ldap_admin_password)}, _become = True).out.stdout.strip()
    ous = cmd.sh(h, script = 'printf %s "$PW" | LDAPTLS_CACERT=/etc/ldap/tls/ca.crt ldapsearch -LLL -H "ldaps://$1" -x -D "cn=admin,$2" -y /dev/stdin -b "$2" -s one "(objectClass=organizationalUnit)" ou',
                    args = [h.address, base], secret_env = {"PW": secret(p.ldap_admin_password)}, _become = True).out.stdout
    return {"whoami": who, "ous": sorted([l.split(": ")[1] for l in ous.splitlines() if l.startswith("ou: ")])}

def keycloak(h, p):
    url = "https://%s:8443" % h.address
    issuer = json.decode(cmd.query(h, script = 'curl -fsS --cacert /etc/keycloak/ca.crt "$1/realms/master/.well-known/openid-configuration"', args = [url], _become = True).out.stdout)["issuer"]
    token = cmd.sh(h, script = 'printf %s "$PW" | curl -fsS --cacert /etc/keycloak/ca.crt -d grant_type=password -d client_id=admin-cli -d username=admin --data-urlencode password@- "$1/realms/master/protocol/openid-connect/token" | grep -c access_token',
                      args = [url], secret_env = {"PW": secret(p.keycloak_admin_password)}, _become = True).out.stdout.strip()
    if token != "1":
        fail("keycloak: no admin token")
    return {"issuer": issuer, "admin_token": True}
