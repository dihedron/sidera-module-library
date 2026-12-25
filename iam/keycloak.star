"""Keycloak from its release archive, served over https with the certificate
given, its realms imported at the first start. Debian and Ubuntu hosts.

    keycloak(h, keycloak_settings(...))

The database is Keycloak's embedded one (dev-file) unless db_url names a
PostgreSQL one, such as a Patroni cluster of this library. Certificates and
keys are given as their contents (keys as secrets), not as paths: a module
from Git reads the files of its own repository, not those of the project that
loads it.
"""

load("@op//cmd", "cmd")
load("@op//file", "file")
load("@op//local", "local")
load("@op//pkg", "pkg")
load("@op//service", "service")
load("@op//user", "user")

TOOLS = tools(
    required = ["grep"],
    provides = provides(packages = ["openjdk-21-jre-headless", "curl"], tools = ["curl"]),
)

HOME = "/opt/keycloak"
ETC = "/etc/keycloak"

def keycloak_settings(
        version,
        sha256,
        admin_password,
        cert,
        key,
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
    cert, key: the PEM of the server's certificate and of its key, a secret.
    hostname: the URL clients reach it at, such as https://id.example.org.
    ca: the PEM of CAs to trust for outgoing TLS (back-channel logout, LDAP).
    realms: name -> the realm's JSON export (a secret if it holds secrets),
      imported at the first start; Keycloak never imports a realm again.
    db_url, db_username, db_password: a PostgreSQL database (jdbc:postgresql:
      URL); the embedded one without db_url.
    reimport: with the embedded database, wipe it when the realms or the
      server's settings change, so that the realms are imported again. It
      deletes every change made in Keycloak since: off by default.
    """
    if db_url and not db_url.startswith("jdbc:postgresql://"):
        fail("keycloak: db_url %r: want jdbc:postgresql://" % db_url)
    if reimport and db_url:
        fail("keycloak: reimport wipes the embedded database only")
    return struct(
        version = version, sha256 = sha256, admin_password = admin_password, cert = cert, key = key,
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

def keycloak(h, s):
    """Installs and starts Keycloak on h; returns when it is ready."""
    pkg.package(h, name = "openjdk-21-jre-headless", update_cache = True, _become = True)
    pkg.package(h, name = "curl", _become = True)
    user.user(h, name = "keycloak", system = True, home = HOME, shell = "/usr/sbin/nologin", create_home = False, _become = True)
    file.directory(h, path = HOME, owner = "keycloak", group = "keycloak", mode = "0755", _become = True)
    file.directory(h, path = "/var/cache/keycloak", mode = "0755", _become = True)
    archive = "/var/cache/keycloak/keycloak-%s.tar.gz" % s.version
    file.download(h, url = "https://github.com/keycloak/keycloak/releases/download/%s/keycloak-%s.tar.gz" % (s.version, s.version),
                  sha256 = s.sha256, dest = archive, mode = "0644", _become = True)
    # unpacked as keycloak: its build at start writes into its home
    file.unpack(h, host_src = archive, dest = HOME, creates = HOME + "/bin/kc.sh", strip = 1, _become = "keycloak")
    file.directory(h, path = ETC, owner = "root", group = "keycloak", mode = "0750", _become = True)
    for d in [HOME + "/data", HOME + "/data/import"]:
        file.directory(h, path = d, mode = "0750", _become = "keycloak")
    file.content(h, path = ETC + "/tls.crt", data = s.cert, mode = "0644", _become = True)
    file.content(h, path = ETC + "/tls.key", secret_data = s.key, mode = "0600", owner = "keycloak", _become = True)
    if s.ca:
        file.content(h, path = ETC + "/ca.crt", data = s.ca, mode = "0644", _become = True)
    changed = False
    for name in sorted(s.realms):
        r = s.realms[name]
        path = "%s/data/import/%s.json" % (HOME, name)
        if type(r) == "secret":
            c = file.content(h, path = path, secret_data = r, mode = "0600", _become = "keycloak")
        else:
            c = file.content(h, path = path, data = r, mode = "0600", _become = "keycloak")
        changed = changed or c.changed
    env = file.content(h, path = ETC + "/keycloak.env", secret_data = environment(s), mode = "0600", _become = True)
    unit = file.content(h, path = "/etc/systemd/system/keycloak.service", mode = "0644", _become = True,
                        data = template.render(local.read(src = "iam/templates/keycloak.service").out.content,
                                               hostname = s.hostname, port = s.port, heap = s.heap, ca = s.ca != ""))
    if s.reimport and (changed or env.changed or unit.changed):
        service.service(h, name = "keycloak", state = "stopped", daemon_reload = True, _become = True)
        file.absent(h, path = HOME + "/data/h2", recurse = True, _become = True)
    service.service(h, name = "keycloak", state = "started", enabled = True, daemon_reload = True, _become = True)
    retry(lambda: ready(h), attempts = 90, delay = "2s")

def ready(h):
    """Fails until the server answers ready on its management port, from h."""
    cmd.query(h, script = "curl -fsk https://127.0.0.1:9000/health/ready | grep -q UP")
