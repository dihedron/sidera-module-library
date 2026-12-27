"""Keycloak from its release archive, served over https with the certificate
given, its realms imported at the first start. Ubuntu, RHEL-like and Alpine
hosts, Debian from 13 on, FreeBSD and OpenBSD: Keycloak needs Java 21. One host,
or a cluster of several on one PostgreSQL database.

    keycloak(hosts, keycloak_settings(...))
    federation(hosts, s, "acme", urls = ["ldaps://..."], ...)

The database is Keycloak's embedded one (dev-file) unless db_url names a
PostgreSQL one, such as a Patroni cluster of this library. Certificates and
keys are given as their contents (keys as secrets), not as paths: a module
from Git reads the files of its own repository, not those of the project that
loads it.
"""

load("@op//cmd", "cmd")
load("@op//file", "file")
load("@op//pkg", "pkg")
load("@op//service", "service")
load("@op//user", "user")
load("//platform/platform.star", "daemon", "places", "platforms", "running")

REQUIRES = requires(sidera = "[0.13.2,)")

TOOLS = tools(
    required = ["grep"],
    provides = provides(packages = ["curl", "java-21-openjdk-headless", "jdk*", "openjdk-21-jre-headless", "openjdk21-jre", "openjdk21-jre-headless", "jq", "tar"], tools = ["curl", "jq", "tar"]),
)

# the release the courses install, unless told otherwise
VERSION = "26.8.4"
SHA256 = "2668ac3b86df262d3ee1356ab90610606d2648ef7f0cce7b718d62be52e9f9cd"

HOME = "/opt/keycloak"
ETC = "/etc/keycloak"
JAVA = {"debian": "openjdk-21-jre-headless", "redhat": "java-21-openjdk-headless", "alpine": "openjdk21-jre-headless", "freebsd": "openjdk21-jre", "openbsd": "jdk%21"}

# where Java is, when it is not on the PATH
JAVA_PATH = {"openbsd": "/usr/local/jdk-21/bin/java"}

def keycloak_settings(
        version,
        sha256,
        admin_password,
        certs,
        keys,
        hostname,
        ca = "",
        realms = {},
        port = 8443,
        heap = "768m",
        db_url = "",
        db_username = "",
        db_password = None,
        reimport = False):
    """What a Keycloak server needs.

    version, sha256: the release, and the SHA-256 of keycloak-VERSION.tar.gz.
    admin_password: the password of the bootstrap admin, admin, a secret.
    certs, keys: by host name, the PEM of each host's certificate, for the name
      in hostname, and of its key, a secret.
    hostname: the URL clients reach it at, such as https://id.example.org; of a
      cluster, that of the load balancer in front of it.
    ca: the PEM of CAs to trust for outgoing TLS (back-channel logout, LDAP).
    realms: name -> the realm's JSON export (a secret if it holds secrets),
      imported at the first start; Keycloak never imports a realm again.
    db_url, db_username, db_password: a PostgreSQL database (jdbc:postgresql:
      URL); the embedded one without db_url. A cluster needs it.
    reimport: with the embedded database, wipe it when the realms or the
      server's settings change, so that the realms are imported again. It
      deletes every change made in Keycloak since: off by default.
    """
    if db_url and not db_url.startswith("jdbc:postgresql://"):
        fail("keycloak: db_url %r: want jdbc:postgresql://" % db_url)
    if reimport and db_url:
        fail("keycloak: reimport wipes the embedded database only")
    return struct(
        version = version, sha256 = sha256, admin_password = admin_password, certs = certs, keys = keys,
        hostname = hostname, ca = ca, realms = realms, port = port, heap = heap,
        db_url = db_url, db_username = db_username, db_password = db_password, reimport = reimport,
    )

def environment(s):
    """The environment file of the service, a secret."""
    lines = ["KC_BOOTSTRAP_ADMIN_USERNAME=admin", "KC_BOOTSTRAP_ADMIN_PASSWORD={{.admin}}"]
    data = {"admin": s.admin_password}
    if s.db_url:
        lines += ["KC_DB=postgres", "KC_DB_URL=" + s.db_url, "KC_DB_USERNAME=" + s.db_username, "KC_DB_PASSWORD={{.db}}"]
        if s.db_password == None:
            fail("keycloak: db_url without db_password")
        data["db"] = s.db_password
    else:
        lines.append("KC_DB=dev-file")
    return template.render("\n".join(lines) + "\n", **data)

def keycloak(hosts, s):
    """Installs and starts Keycloak on hosts; returns when it is ready on each,
    and the members of a cluster reach each other."""
    if not hosts:
        fail("keycloak: no hosts")
    if len(hosts) > 1 and not s.db_url:
        fail("keycloak: a cluster needs a PostgreSQL database: db_url")
    for h in hosts:
        if h.name not in s.certs or h.name not in s.keys:
            fail("keycloak: no certificate or key for %s" % h.name)
    ps = platforms(hosts, sorted(JAVA), "keycloak")
    for h in hosts:
        if ps[h.name].os_id == "debian" and ps[h.name].version == "12":
            fail("keycloak: %s runs Debian 12, which has no Java 21" % h.name)
        if ps[h.name].family == "openbsd" and not file.stat(h, path = "/usr/X11R6/lib").out.exists:
            fail("keycloak: %s has no X11 libraries, which OpenBSD's Java needs: install its file sets xbase, xfont, xserv and xshare" % h.name)
    join([spawn(install, h, ps[h.name], s) for h in hosts])
    # one after another: the first makes the database's tables and the realms,
    # and clients go on with the others
    for h in hosts:
        server(h, ps[h.name], s, len(hosts) > 1)
    for h in hosts:
        for o in hosts:
            if o.name != h.name:
                reaches(h, o)

def install(h, p, s):
    """Java, and Keycloak's release, on one host."""
    pkg.package(h, name = JAVA[p.family], update_cache = True, _become = True)
    for name in ["curl", "tar"] if p.kernel == "linux" else ["curl"]:
        pkg.package(h, name = name, _become = True)
    places(h, p, ["/opt"])
    user.group(h, name = "keycloak", system = True, _become = True)
    user.user(h, name = "keycloak", group = "keycloak", system = True, home = HOME, shell = p.nologin, create_home = False, _become = True)
    file.directory(h, path = HOME, owner = "keycloak", group = "keycloak", mode = "0755", _become = True)
    file.directory(h, path = "/var/cache/keycloak", mode = "0755", _become = True)
    archive = "/var/cache/keycloak/keycloak-%s.tar.gz" % s.version
    file.download(h, url = "https://github.com/keycloak/keycloak/releases/download/%s/keycloak-%s.tar.gz" % (s.version, s.version),
                  sha256 = s.sha256, dest = archive, mode = "0644", _become = True)
    # unpacked as keycloak: its build at start writes into its home
    file.unpack(h, host_src = archive, dest = HOME, creates = HOME + "/bin/kc.sh", strip = 1, _become = "keycloak")

def server(h, p, s, clustered):
    """The files and the service of one host; returns when it is ready."""
    file.directory(h, path = ETC, owner = "root", group = "keycloak", mode = "0750", _become = True)
    for d in [HOME + "/data", HOME + "/data/import"]:
        file.directory(h, path = d, mode = "0750", _become = "keycloak")
    tls = [
        file.content(h, path = ETC + "/tls.crt", data = s.certs[h.name], mode = "0644", _become = True).changed,
        file.content(h, path = ETC + "/tls.key", secret_data = s.keys[h.name], mode = "0600", owner = "keycloak", _become = True).changed,
    ]
    if s.ca:
        tls.append(file.content(h, path = ETC + "/ca.crt", data = s.ca, mode = "0644", _become = True).changed)
    changed = False
    for name in sorted(s.realms):
        r = s.realms[name]
        path = "%s/data/import/%s.json" % (HOME, name)
        if type(r) == "secret":
            c = file.content(h, path = path, secret_data = r, mode = "0600", _become = "keycloak")
        else:
            c = file.content(h, path = path, data = r, mode = "0600", _become = "keycloak")
        changed = changed or c.changed
    env = file.content(h, path = ETC + "/keycloak.env", secret_data = environment(s), _become = True,
                       # OpenBSD's service reads it as its user, the others' as root
                       **(dict(mode = "0640", group = "keycloak") if p.family == "openbsd" else dict(mode = "0600")))
    args = ["start", "--import-realm", "--hostname=" + s.hostname, "--https-port=%d" % s.port, "--http-enabled=false", "--health-enabled=true",
            "--https-certificate-file=" + ETC + "/tls.crt", "--https-certificate-key-file=" + ETC + "/tls.key"]
    if s.ca:
        args.append("--truststore-paths=" + ETC + "/ca.crt")
    if clustered:
        # the members find each other in the database, which also holds the
        # certificates they make for the traffic between them
        args += ["--cache=ispn", "--cache-stack=jdbc-ping", "--cache-embedded-mtls-enabled=true", "--cache-embedded-network-bind-address=" + h.address]
    else:
        args.append("--cache=local")
    unit = daemon(h, p, "keycloak", description = "Keycloak", command = HOME + "/bin/kc.sh", args = args, user = "keycloak",
                  env_file = ETC + "/keycloak.env", env = dict({"JAVA_OPTS_KC_HEAP": "-Xmx" + s.heap}, **({"JAVA": JAVA_PATH[p.family]} if p.family in JAVA_PATH else {})),
                  process = "(/bin/sh %s/bin/kc.sh|%s) .*" % (HOME, JAVA_PATH[p.family]) if p.family in JAVA_PATH else "")
    if s.reimport and (changed or env.changed or unit):
        service.service(h, name = "keycloak", state = "stopped", daemon_reload = p.init == "systemd", _become = True)
        file.absent(h, path = HOME + "/data/h2", recurse = True, _become = True)
    # a restart imports a realm that is new; one that exists stays as it is
    running(h, p, "keycloak", restart = changed or any(tls) or env.changed or unit)
    retry(lambda: ready(h), attempts = 90, delay = "2s")

def ready(h):
    """Fails until the server answers ready on its management port, from h."""
    cmd.query(h, script = "curl -fsk https://127.0.0.1:9000/health/ready | grep -q UP")

def reaches(h, other):
    """Fails unless h can connect to the cluster's ports on other: without them
    each goes on alone, and says nothing."""
    for port in ["7800", "57800"]:  # the traffic, and who is still there
        cmd.query(h, src = "keycloak/scripts/reaches.sh", args = [other.address, port])

def federation(hosts, s, realm, urls, users, bind_dn, bind_password, name = "ldap"):
    """Lets the people of an LDAP directory log in to a realm, which is made if
    it is missing. Compares first, so that a new URL or password is applied and
    a second run changes nothing. Keycloak only reads the directory. What this
    function does not set, such as the mappers, stays as it is in Keycloak.

    hosts, s: those of keycloak(), which runs already.
    urls: the ldaps:// URL of each server of the directory; the first that
      answers is used.
    users: the DN above the people, such as ou=people,dc=example,dc=org.
    bind_dn, bind_password: the account that Keycloak reads with, and its
      password, a secret.
    name: that of the federation in Keycloak.
    """
    for u in urls:
        if not u.startswith("ldaps://"):
            fail("keycloak: federation: %r: want ldaps://" % u)
    config = {
        "enabled": "true", "vendor": "other", "editMode": "READ_ONLY", "importEnabled": "true",
        "connectionUrl": " ".join(urls), "useTruststoreSpi": "always", "connectionTimeout": "5000", "readTimeout": "10000",
        "usersDn": users, "bindDn": bind_dn, "authType": "simple", "searchScope": "1",
        "usernameLDAPAttribute": "uid", "rdnLDAPAttribute": "uid", "uuidLDAPAttribute": "entryUUID", "userObjectClasses": "inetOrgPerson",
    }
    h = hosts[0]
    pkg.package(h, name = "jq", _become = True)
    cmd.ensure(h, src = "keycloak/scripts/federation.sh", args = ["https://127.0.0.1:%d" % s.port, realm, name],
               env = {"CONFIG": json.encode({k: [v] for k, v in config.items()})}, secret_env = {"ADMIN": s.admin_password, "BIND": bind_password})
