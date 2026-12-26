"""OpenLDAP and Keycloak on the fleet's hosts (iam/openldap.star,
iam/keycloak.star), from a checkout of this library.

sidera course apply -f fleet.star -p tls=pki -p domain=example.org iam/site.star

tls is a directory of the project with ca.crt, and NAME.crt and NAME.key for
the two hosts. Keycloak's admin is admin; LDAP's is cn=admin of the domain's
base. The directory starts empty but for ou=people, ou=groups and
ou=services, and Keycloak with its master realm, plus the realm of the realm
parameter if it is set.
"""

load("@op//local", "local")
load("//iam/keycloak.star", "keycloak", "keycloak_settings")
load("//iam/openldap.star", "base_of", "directory", "ldap_settings", "tree")

REQUIRES = requires(sidera = "[0.13.0,)")

PARAMS = params(
    ldap = param.string(default = "host:ldap1", doc = "the host of OpenLDAP, a selection of one host; empty: none"),
    keycloak = param.string(default = "host:kc1", doc = "the host of Keycloak, a selection of one host; empty: none"),
    tls = param.string(doc = "directory of the project with ca.crt, NAME.crt and NAME.key"),
    domain = param.string(doc = "the DNS domain of the directory, which gives its base DN"),
    ldap_admin_password = param.secret(doc = "password of cn=admin"),
    keycloak_admin_password = param.secret(doc = "password of Keycloak's admin"),
    keycloak_version = param.string(default = "26.8.4", doc = "Keycloak's release"),
    keycloak_sha256 = param.string(default = "2668ac3b86df262d3ee1356ab90610606d2648ef7f0cce7b718d62be52e9f9cd", doc = "SHA-256 of keycloak-VERSION.tar.gz (the default is that of 26.8.4)"),
    epel = param.bool(default = False, doc = "on RHEL-like hosts, enable EPEL, which has the server of OpenLDAP"),
    keycloak_url = param.string(default = "", doc = "the URL clients reach Keycloak at (default: https://HOST:8443)"),
    realm = param.string(default = "", doc = "a realm export (JSON) of the project to import, NAME.json"),
)

def one(ctx, sel):
    hosts = [h for h in ctx.fleet.select(sel)]
    if len(hosts) != 1:
        fail("iam: %r selects %d hosts, not one" % (sel, len(hosts)))
    return hosts[0]

def main(ctx):
    p = ctx.params
    read = lambda f: local.read(src = p.tls + "/" + f).out.content
    if p.ldap:
        ldap(one(ctx, p.ldap), p, read)
    if p.keycloak:
        login(one(ctx, p.keycloak), p, read)

def ldap(lh, p, read):
    directory(lh, ldap_settings(
        domain = p.domain, admin_password = p.ldap_admin_password,
        ca = read("ca.crt"), cert = read(lh.name + ".crt"), key = secret("file:%s/%s.key" % (p.tls, lh.name)),
        tree = tree(base_of(p.domain)), epel = p.epel,
    ))

def login(kh, p, read):
    realms = {}
    if p.realm:
        realms[p.realm.split("/")[-1].removesuffix(".json")] = local.read(src = p.realm).out.content
    keycloak(kh, keycloak_settings(
        version = p.keycloak_version, sha256 = p.keycloak_sha256, admin_password = p.keycloak_admin_password,
        cert = read(kh.name + ".crt"), key = secret("file:%s/%s.key" % (p.tls, kh.name)), ca = read("ca.crt"),
        hostname = p.keycloak_url or "https://%s:8443" % kh.address, realms = realms,
    ))
