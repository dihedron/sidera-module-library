"""OpenLDAP and Keycloak on the fleet's hosts, by the modules openldap and
keycloak, and the first as the people of a realm of the second.

    sidera course apply -f fleet.star -p tls=pki -p domain=example.org \\
        -p realm=acme iam/main.star

Each takes one host, or several as a cluster. A cluster of Keycloak needs a
PostgreSQL database: the one of db_url, or one that the module patroni makes on
the hosts of db.

tls is a directory of the project with ca.crt, and NAME.crt and NAME.key for
each host. Keycloak's admin is admin; LDAP's is cn=admin of the domain's base.
The directory starts empty but for ou=people, ou=groups and ou=services.
"""

load("@op//local", "local")
load("//keycloak/keycloak.star", "SHA256", "VERSION", "federation", "keycloak", "keycloak_settings")
load("//openldap/openldap.star", "account", "base_of", "directory", "ldap_settings", "tree")
load("//patroni/cluster.star", "cluster", "database", "settings")

REQUIRES = requires(sidera = "[0.13.2,)")

PARAMS = params(
    ldap = param.string(default = "host:ldap1", doc = "the hosts of OpenLDAP: 1, 2 or 3; empty: none"),
    keycloak = param.string(default = "host:kc1", doc = "the hosts of Keycloak; several are a cluster; empty: none"),
    tls = param.string(doc = "directory of the project with ca.crt, NAME.crt and NAME.key"),
    domain = param.string(doc = "the DNS domain of the directory, which gives its base DN"),
    ldap_admin_password = param.secret(default = "env:LDAP_ADMIN", doc = "password of cn=admin"),
    ldap_replicator_password = param.secret(default = "env:LDAP_REPLICATOR", doc = "password the hosts of OpenLDAP read each other with; used with several"),
    epel = param.bool(default = False, doc = "on RHEL-like hosts, enable EPEL, which has the server of OpenLDAP"),
    keycloak_admin_password = param.secret(default = "env:KC_ADMIN", doc = "password of Keycloak's admin"),
    keycloak_version = param.string(default = VERSION, doc = "Keycloak's release"),
    keycloak_sha256 = param.string(default = SHA256, doc = "SHA-256 of keycloak-VERSION.tar.gz (the default is that of " + VERSION + ")"),
    keycloak_url = param.string(default = "", doc = "the URL clients reach Keycloak at (default, with one host: https://HOST:8443)"),
    realm = param.string(default = "", doc = "the realm whose people are those of the directory, made if it is missing; empty: the two are not connected"),
    realm_export = param.string(default = "", doc = "a realm export (JSON) of the project to import once, NAME.json"),
    federation_password = param.secret(default = "env:KC_LDAP", doc = "password that Keycloak reads the directory with; used with realm"),
    db = param.string(default = "", doc = "the hosts to make a PostgreSQL cluster for Keycloak on: 3 or 5; empty: none"),
    db_url = param.string(default = "", doc = "a PostgreSQL database that is there, jdbc:postgresql://..."),
    db_username = param.string(default = "keycloak", doc = "the user of db_url"),
    db_password = param.secret(default = "env:KC_DB_PASSWORD", doc = "password of Keycloak's database; used with db or db_url"),
    db_clients = param.list(of = "string", default = [], doc = "CIDRs that may connect to the PostgreSQL cluster of db, besides the hosts of Keycloak"),
    postgres_password = param.secret(default = "env:PG_PASSWORD", doc = "password of the superuser postgres; used with db"),
    pg_replicator_password = param.secret(default = "env:REPL_PASSWORD", doc = "password of PostgreSQL's replication user; used with db"),
)

def main(ctx):
    if ctx.fleet.limit:
        fail("iam: --limit would set up a member of a cluster as if it were alone: name the hosts in the parameters")
    p = ctx.params
    iam(some(ctx, p.ldap), some(ctx, p.keycloak), some(ctx, p.db), p, lambda f: local.read(src = p.tls + "/" + f).out.content)

def some(ctx, sel):
    """The hosts that sel selects; none only if it is empty."""
    hosts = [h for h in ctx.fleet.select(sel)] if sel else []
    if sel and not hosts:
        fail("iam: %r selects no host" % sel)
    return hosts

def iam(lhs, khs, dbs, p, read):
    """The directory on lhs, the database on dbs, Keycloak on khs, and the
    federation; read gives a file of the directory p.tls."""
    # all that can be refused is, before anything changes
    if p.realm and not (lhs and khs):
        fail("iam: realm connects Keycloak to the directory: it needs both")
    if not p.realm.replace("-", "").replace("_", "").isalnum() and p.realm:
        fail("iam: realm %r: want a name; a file is the realm_export" % p.realm)
    if dbs and p.db_url:
        fail("iam: db makes a database, and db_url names one that is there: give one of them")
    if len(khs) > 1 and not (dbs or p.db_url):
        fail("iam: a cluster of Keycloak needs a PostgreSQL database: db or db_url")
    if len(khs) > 1 and not p.keycloak_url:
        fail("iam: a cluster of Keycloak needs keycloak_url, the address in front of it")
    if lhs:
        ldap(lhs, p, read)
    if khs:
        s = login(khs, dbs, p, read)
    if p.realm:
        base = base_of(p.domain)
        dn = "cn=keycloak,ou=services," + base
        account(lhs, dn, p.federation_password)
        federation(khs, s, p.realm, ["ldaps://" + h.address for h in lhs], "ou=people," + base, dn, p.federation_password)

def certs(hosts, p, read):
    """The certificates and the keys of hosts, by name."""
    return {h.name: read(h.name + ".crt") for h in hosts}, {h.name: secret("file:%s/%s.key" % (p.tls, h.name)) for h in hosts}

def ldap(lhs, p, read):
    crt, key = certs(lhs, p, read)
    directory(lhs, ldap_settings(
        domain = p.domain, admin_password = p.ldap_admin_password, replicator_password = p.ldap_replicator_password,
        ca = read("ca.crt"), certs = crt, keys = key, tree = tree(base_of(p.domain)), epel = p.epel,
    ))

def login(khs, dbs, p, read):
    """Keycloak, on the database of dbs if there are any; returns its
    settings."""
    crt, key = certs(khs, p, read)
    url = postgresql(dbs, khs, p, read) if dbs else p.db_url
    s = keycloak_settings(
        version = p.keycloak_version, sha256 = p.keycloak_sha256, admin_password = p.keycloak_admin_password,
        ca = read("ca.crt"), certs = crt, keys = key, hostname = p.keycloak_url or "https://%s:8443" % khs[0].address,
        realms = {p.realm_export.split("/")[-1].removesuffix(".json"): local.read(src = p.realm_export).out.content} if p.realm_export else {},
        db_url = url, db_username = "keycloak" if dbs else p.db_username, db_password = p.db_password,
    )
    keycloak(khs, s)
    return s

def postgresql(dbs, khs, p, read):
    """A Patroni cluster with the database keycloak, which lets khs in; returns
    its URL, which names every member and finds the primary."""
    crt, key = certs(dbs, p, read)
    s = settings(ca = read("ca.crt"), certs = crt, keys = key, postgres_password = p.postgres_password,
                 replicator_password = p.pg_replicator_password, clients = clients_of(khs, p.db_clients))
    cluster(dbs, s)
    database(dbs, s, "keycloak", p.db_password)
    return url_of(dbs)

def clients_of(khs, more):
    """The CIDRs PostgreSQL lets in: the hosts of Keycloak, and more."""
    return [h.address + "/32" for h in khs] + list(more)

def url_of(dbs):
    """The database keycloak on the members dbs of a cluster."""
    return "jdbc:postgresql://" + ",".join([h.address + ":5432" for h in dbs]) + "/keycloak?targetServerType=primary&sslmode=verify-full&sslrootcert=/etc/keycloak/ca.crt"
