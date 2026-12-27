r"""Installs Keycloak on the hosts of the fleet.

  sidera course apply -f fleet.star -p hosts=host:kc1 -p tls=pki \
      -p admin_password=env:KC_ADMIN keycloak/install.star

One host uses the embedded database, or a PostgreSQL one that db_url names; several
are a cluster, which needs db_url and url. tls is a directory of the project with
ca.crt, and NAME.crt and NAME.key for each host. The administrator is admin. A
second run changes nothing. keycloak.star does the work.
"""

load("@op//local", "local")
load("//keycloak/keycloak.star", "SHA256", "VERSION", "keycloak", "keycloak_settings")

REQUIRES = requires(sidera = "[0.13.2,)")

PARAMS = params(
    hosts = param.string(default = "group:kc", doc = "the hosts; several are a cluster, which needs db_url and url"),
    tls = param.string(doc = "directory of the project with ca.crt, NAME.crt and NAME.key"),
    admin_password = param.secret(doc = "password of the admin"),
    version = param.string(default = VERSION, doc = "Keycloak's release"),
    sha256 = param.string(default = SHA256, doc = "SHA-256 of keycloak-VERSION.tar.gz; give it with another version"),
    url = param.string(default = "", doc = "the URL clients reach it at (default, with one host: https://HOST:8443)"),
    realm = param.string(default = "", doc = "a realm export (JSON) of the project to import, NAME.json"),
    db_url = param.string(default = "", doc = "a PostgreSQL database, jdbc:postgresql://...; empty: the embedded one"),
    db_username = param.string(default = "keycloak", doc = "the user of db_url"),
    db_password = param.secret(default = "env:KC_DB_PASSWORD", doc = "the password of db_username; used with db_url"),
)

def main(ctx):
    """Installs Keycloak, or brings it to the parameters.

    Fails:
      As keycloak_settings() and keycloak() of keycloak.star; or when several hosts
      have no url.
    """
    if ctx.fleet.limit:
        fail("keycloak: --limit would set up a member of a cluster as if it were alone: name the hosts in the parameters")
    p = ctx.params
    hosts = [h for h in ctx.fleet.select(p.hosts)]
    if len(hosts) != 1 and not p.url:
        fail("keycloak: %r selects %d hosts: a cluster needs url, the address in front of it" % (p.hosts, len(hosts)))
    # Certificates go as their text; a key as a reference, which only the operation
    # that writes it reads.
    read = lambda f: local.read(src = p.tls + "/" + f).out.content
    # The name of the realm is that of its file.
    realms = {p.realm.split("/")[-1].removesuffix(".json"): local.read(src = p.realm).out.content} if p.realm else {}
    keycloak(hosts, keycloak_settings(
        version = p.version, sha256 = p.sha256, admin_password = p.admin_password, ca = read("ca.crt"),
        certs = {h.name: read(h.name + ".crt") for h in hosts}, keys = {h.name: secret("file:%s/%s.key" % (p.tls, h.name)) for h in hosts},
        hostname = p.url or "https://%s:8443" % hosts[0].address, realms = realms,
        db_url = p.db_url, db_username = p.db_username, db_password = p.db_password,
    ))
