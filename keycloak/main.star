"""Keycloak on one host (keycloak/keycloak.star), with its embedded database.

    sidera course apply -f fleet.star -p host=host:kc1 -p tls=pki \\
        -p admin_password=env:KC_ADMIN keycloak/main.star

tls is a directory of the project with ca.crt, and NAME.crt and NAME.key for
the host. The administrator is admin.
"""

load("@op//local", "local")
load("//keycloak/keycloak.star", "SHA256", "VERSION", "keycloak", "keycloak_settings")

REQUIRES = requires(sidera = "[0.13.0,)")

PARAMS = params(
    host = param.string(default = "host:kc1", doc = "the host, a selection of one"),
    tls = param.string(doc = "directory of the project with ca.crt, NAME.crt and NAME.key"),
    admin_password = param.secret(doc = "password of the admin"),
    version = param.string(default = VERSION, doc = "Keycloak's release"),
    sha256 = param.string(default = SHA256, doc = "SHA-256 of keycloak-VERSION.tar.gz (the default is that of " + VERSION + ")"),
    url = param.string(default = "", doc = "the URL clients reach it at (default: https://HOST:8443)"),
    realm = param.string(default = "", doc = "a realm export (JSON) of the project to import, NAME.json"),
)

def main(ctx):
    p = ctx.params
    hosts = [h for h in ctx.fleet.select(p.host)]
    if len(hosts) != 1:
        fail("keycloak: %r selects %d hosts, not one" % (p.host, len(hosts)))
    h = hosts[0]
    read = lambda f: local.read(src = p.tls + "/" + f).out.content
    realms = {p.realm.split("/")[-1].removesuffix(".json"): local.read(src = p.realm).out.content} if p.realm else {}
    keycloak(h, keycloak_settings(
        version = p.version, sha256 = p.sha256, admin_password = p.admin_password, ca = read("ca.crt"), cert = read(h.name + ".crt"),
        key = secret("file:%s/%s.key" % (p.tls, h.name)), hostname = p.url or "https://%s:8443" % h.address, realms = realms,
    ))
