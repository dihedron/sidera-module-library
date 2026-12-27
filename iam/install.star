r"""Makes an identity service: OpenLDAP for the people, Keycloak for the logins.

  sidera course apply -f fleet.star -p domain=example.org -p realm=acme iam/install.star

The modules openldap and keycloak do the work, and with realm the people of the
directory log in to a realm of Keycloak. Each takes one host, or several as a
cluster. A cluster of Keycloak needs a PostgreSQL database: the one of db_url, or
one that the module patroni makes on the hosts of db.

It makes the certificates and the passwords, in secrets/openldap-DOMAIN,
secrets/patroni-pg, secrets/keycloak-keycloak and secrets/iam-DOMAIN. With -p tls=pki
it takes your certificates: pki is a directory of the project with ca.crt, and
NAME.crt and NAME.key for each host. Keycloak's administrator is admin; the
directory's is cn=admin of the domain's base. The directory starts empty but for
ou=people, ou=groups and ou=services. A second run changes nothing.
"""

load("@op//local", "local")
load("//certs/certs.star", "authority", "password")
load("//keycloak/keycloak.star", "VERSION", "federation", "keycloak", "keycloak_settings")
load("//openldap/openldap.star", "account", "base_of", "directory", "ldap_settings", "tree", "version_of")
load("//patroni/cluster.star", "cluster", "database", "settings")

REQUIRES = requires(sidera = "[0.18.0,)")

# What a password parameter has when none is given: it names no file.
MADE = "file:made-by-the-course"

PARAMS = params(
    ldap = param.string(default = "host:ldap1", doc = "the hosts of OpenLDAP: 1, 2 or 3; empty: none"),
    keycloak = param.string(default = "host:kc1", doc = "the hosts of Keycloak; several are a cluster; empty: none"),
    tls = param.string(default = "", doc = "directory of the project with ca.crt, NAME.crt and NAME.key; empty: the course makes them"),
    trust = param.string(default = "", doc = "a file of the project with more CAs that Keycloak trusts, such as that of the server of db_url"),
    secrets = param.string(default = "secrets", doc = "the directory of the project for what the course makes"),
    domain = param.string(doc = "the DNS domain of the directory, which gives its base DN"),
    ldap_admin_password = param.secret(default = MADE, doc = "password of cn=admin; left out: one is made"),
    ldap_replicator_password = param.secret(default = MADE, doc = "password the hosts of OpenLDAP read each other with; left out: one is made, for several"),
    epel = param.bool(default = False, doc = "on RHEL-like hosts, enable EPEL, which has the server of OpenLDAP"),
    keycloak_admin_password = param.secret(default = MADE, doc = "password of Keycloak's admin; left out: one is made"),
    keycloak_version = param.string(default = VERSION, doc = "Keycloak's release"),
    keycloak_sha256 = param.string(default = "", doc = "SHA-256 of keycloak-VERSION.tar.gz; empty for a release that the module knows"),
    keycloak_url = param.string(default = "", doc = "the URL clients reach Keycloak at (default, with one host: https://HOST:8443)"),
    realm = param.string(default = "", doc = "the realm whose people are those of the directory, made if it is missing; empty: the two are not connected"),
    realm_export = param.string(default = "", doc = "a realm export (JSON) of the project to import once, NAME.json"),
    federation_password = param.secret(default = MADE, doc = "password that Keycloak reads the directory with, with realm; left out: one is made"),
    db = param.string(default = "", doc = "the hosts to make a PostgreSQL cluster for Keycloak on: 3 or 5; empty: none"),
    db_url = param.string(default = "", doc = "a PostgreSQL database that is there, jdbc:postgresql://..."),
    db_username = param.string(default = "keycloak", doc = "the user of db_url"),
    db_password = param.secret(default = MADE, doc = "password of Keycloak's database; needed with db_url; left out with db: one is made"),
    db_clients = param.list(of = "string", default = [], doc = "CIDRs that may connect to the PostgreSQL cluster of db, besides the hosts of Keycloak"),
    postgres_password = param.secret(default = MADE, doc = "password of the superuser postgres, with db; left out: one is made"),
    pg_replicator_password = param.secret(default = MADE, doc = "password of PostgreSQL's replication user, with db; left out: one is made"),
)

def main(ctx):
    """Makes the parts that the parameters name, or brings them to the parameters.

    Fails:
      As iam().
    """
    if ctx.fleet.limit:
        fail("iam: --limit would set up a member of a cluster as if it were alone: name the hosts in the parameters")
    p = ctx.params
    iam(some(ctx, p.ldap), some(ctx, p.keycloak), some(ctx, p.db), p, lambda f: local.read(src = p.tls + "/" + f).out.content)

def some(ctx, sel):
    """Selects hosts of the fleet, or none when none are asked for.

    Args:
      ctx (ctx): the context of the run.
      sel (string): the selection, such as "group:kc"; empty gives no hosts.

    Returns:
      list[host]: the hosts.

    Fails:
      When sel is not empty and selects nothing, which is a mistake in the parameters.

    Example:
      dbs = some(ctx, ctx.params.db)
    """
    hosts = [h for h in ctx.fleet.select(sel)] if sel else []
    if sel and not hosts:
        fail("iam: %r selects no host" % sel)
    return hosts

def iam(lhs, khs, dbs, p, read):
    """Makes the directory, the database, Keycloak and the federation, in this order.

    Args:
      lhs (list[host]): the hosts of the directory; empty makes none.
      khs (list[host]): the hosts of Keycloak; empty makes none.
      dbs (list[host]): the hosts of a PostgreSQL cluster for Keycloak; empty makes
        none.
      p (struct): the parameters of the course.
      read (function): gives the text of a file of the directory p.tls, by its name.

    Fails:
      Before anything changes: when realm is given without both the directory and
      Keycloak, or is not a name; when both db and db_url are given, or db_url without
      its password; or when a cluster of Keycloak has no database or no keycloak_url. Later: as the functions of the
      modules that do the work.

    Example:
      iam(some(ctx, p.ldap), some(ctx, p.keycloak), [], p, read)
    """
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
    if p.db_url and not given(p.db_password):
        fail("iam: db_url needs db_password, the password of %s" % p.db_username)
    if lhs:
        ldap(lhs, p, read)
    if khs:
        s = login(khs, dbs, p, read, trusted(lhs, dbs, p, read))
    if p.realm:
        reader = given(p.federation_password) or made(p, "federation.password")
        if s == None or reader == None or not version_of(lhs[0]):
            log.info("iam: the connection needs the directory and Keycloak, which a simulation does not install")
            return
        # Keycloak reads the directory with an account of its own.
        base = base_of(p.domain)
        dn = "cn=keycloak,ou=services," + base
        account(lhs, dn, reader)
        federation(khs, s, p.realm, ["ldaps://" + h.address for h in lhs], "ou=people," + base, dn, reader)

def given(s):
    """Tells a password that was given from one that the course makes.

    Args:
      s (secret): a parameter.

    Returns:
      optional[secret]: the password, or None when the parameter was left out.

    Example:
      admin = given(p.ldap_admin_password)
    """
    return None if s.ref == MADE else s

def made(p, name):
    """Keeps a password of the service in the project, and makes it if it is missing.

    Args:
      p (struct): the parameters of the course; secrets and domain count.
      name (string): the file, in SECRETS/iam-DOMAIN.

    Returns:
      optional[secret]: the password, or None in a simulation that would make it.

    Example:
      reader = made(p, "federation.password")
    """
    return password(struct(dir = "%s/iam-%s" % (p.secrets, p.domain)), name)

def tls(hosts, p, read):
    """Collects the certificates and the keys of hosts, if they are given.

    Args:
      hosts (list[host]): the hosts.
      p (struct): the parameters of the course.
      read (function): gives the text of a file of the directory p.tls, by its name.

    Returns:
      dict: certs and keys, two maps by the name of the host: the PEM of each
        certificate, and each key, a secret. Empty when the course makes them.

    Fails:
      When a certificate is missing.

    Example:
      s = settings(ca = read("ca.crt"), **tls(hosts, p, read))
    """
    if not p.tls:
        return {}
    return dict(
        certs = {h.name: read(h.name + ".crt") for h in hosts},
        keys = {h.name: secret("file:%s/%s.key" % (p.tls, h.name)) for h in hosts},
    )

def trusted(lhs, dbs, p, read):
    """Gives the CAs of what Keycloak connects to: the directory and the database.

    Args:
      lhs (list[host]): the hosts of the directory.
      dbs (list[host]): the hosts of the PostgreSQL cluster.
      p (struct): the parameters of the course.
      read (function): gives the text of a file of the directory p.tls, by its name.

    Returns:
      string: their PEMs, one after another, and what p.trust holds.

    Fails:
      When a file is missing, or a CA of the project has ended.

    Example:
      ca = trusted(lhs, dbs, p, read)
    """
    pems = [local.read(src = p.trust).out.content] if p.trust else []
    if p.tls:
        pems.append(read("ca.crt"))
    else:
        # the names that openldap and patroni give their CAs
        for name in (["openldap-" + p.domain] if lhs else []) + (["patroni-pg"] if dbs else []):
            pem = authority(p.secrets, name).pem
            # in a simulation it may not be there yet
            pems.append(pem if is_known(pem) else "")
    return "\n".join([pem.strip() for pem in pems]) + "\n" if pems else ""

def ldap(lhs, p, read):
    """Makes the directory on its hosts, with an empty tree.

    Args:
      lhs (list[host]): the hosts of the directory.
      p (struct): the parameters of the course.
      read (function): gives the text of a file of the directory p.tls, by its name.

    Fails:
      As directory() of openldap.star.

    Example:
      ldap(lhs, p, read)
    """
    directory(lhs, ldap_settings(
        domain = p.domain, admin_password = given(p.ldap_admin_password), replicator_password = given(p.ldap_replicator_password),
        ca = read("ca.crt") if p.tls else "", tree = tree(base_of(p.domain)), epel = p.epel, secrets = p.secrets, **tls(lhs, p, read)
    ))

def login(khs, dbs, p, read, ca = ""):
    """Makes Keycloak on its hosts, and before it the database if there are hosts for it.

    Args:
      khs (list[host]): the hosts of Keycloak.
      dbs (list[host]): the hosts of its PostgreSQL cluster; empty uses p.db_url.
      p (struct): the parameters of the course.
      read (function): gives the text of a file of the directory p.tls, by its name.
      ca (string): the PEM of the CAs that Keycloak trusts, from trusted().

    Returns:
      optional[struct]: the settings of Keycloak, for federation(); None in a simulation
        of a new one.

    Fails:
      As postgresql() and keycloak().

    Example:
      s = login(khs, dbs, p, read, trusted(lhs, dbs, p, read))
    """
    pw = given(p.db_password) or (made(p, "db.password") if dbs else None)
    url = postgresql(dbs, khs, p, read, pw) if dbs else p.db_url
    return keycloak(khs, keycloak_settings(
        version = p.keycloak_version, sha256 = p.keycloak_sha256, admin_password = given(p.keycloak_admin_password),
        ca = ca, secrets = p.secrets, hostname = p.keycloak_url or "https://%s:8443" % khs[0].address,
        realms = {p.realm_export.split("/")[-1].removesuffix(".json"): local.read(src = p.realm_export).out.content} if p.realm_export else {},
        db_url = url, db_username = "keycloak" if dbs else p.db_username,
        # none in a simulation that would make it: any text will do there
        db_password = pw or "not made yet", **tls(khs, p, read)
    ))

def postgresql(dbs, khs, p, read, pw):
    """Makes a PostgreSQL cluster with the database keycloak.

    Args:
      dbs (list[host]): the members: 3 or 5.
      khs (list[host]): the hosts of Keycloak, which it lets in.
      p (struct): the parameters of the course.
      read (function): gives the text of a file of the directory p.tls, by its name.
      pw (optional[secret]): the password of the database; None in a simulation that
        would make it.

    Returns:
      string: the URL of the database, as url_of() makes it.

    Fails:
      As cluster() and database() of patroni/cluster.star.

    Example:
      url = postgresql(dbs, khs, p, read, secret("env:KC_DB_PASSWORD"))
    """
    s = settings(ca = read("ca.crt") if p.tls else "", postgres_password = given(p.postgres_password),
                 replicator_password = given(p.pg_replicator_password), clients = clients_of(khs, p.db_clients), secrets = p.secrets, **tls(dbs, p, read))
    if cluster(dbs, s) != "simulated" and pw:
        database(dbs, s, "keycloak", pw)
    return url_of(dbs)

def clients_of(khs, more):
    """Gives the addresses that PostgreSQL lets in.

    Args:
      khs (list[host]): the hosts of Keycloak.
      more (list[string]): other addresses, as CIDRs.

    Returns:
      list[string]: the CIDRs.

    Example:
      clients_of(khs, ["192.0.2.0/24"])
    """
    return [h.address + "/32" for h in khs] + list(more)

def url_of(dbs):
    """Gives the URL of the database keycloak in a cluster.

    It names every member, and the driver finds the primary and checks the
    certificate of the server.

    Args:
      dbs (list[host]): the members.

    Returns:
      string: the jdbc:postgresql: URL.

    Example:
      url = url_of(dbs)
    """
    return "jdbc:postgresql://" + ",".join([h.address + ":5432" for h in dbs]) + "/keycloak?targetServerType=primary&sslmode=verify-full&sslrootcert=/etc/keycloak/ca.crt"
