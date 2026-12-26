"""An OpenLDAP directory on one host (openldap/openldap.star).

    sidera course apply -f fleet.star -p host=host:ldap1 -p tls=pki \\
        -p domain=example.org -p admin_password=env:LDAP_ADMIN openldap/main.star

tls is a directory of the project with ca.crt, and NAME.crt and NAME.key for
the host. The administrator is cn=admin of the domain's base. The directory
starts empty but for ou=people, ou=groups and ou=services.
"""

load("@op//local", "local")
load("//openldap/openldap.star", "base_of", "directory", "ldap_settings", "tree")

REQUIRES = requires(sidera = "[0.13.0,)")

PARAMS = params(
    host = param.string(default = "host:ldap1", doc = "the host, a selection of one"),
    tls = param.string(doc = "directory of the project with ca.crt, NAME.crt and NAME.key"),
    domain = param.string(doc = "the DNS domain of the directory, which gives its base DN"),
    admin_password = param.secret(doc = "password of cn=admin"),
    epel = param.bool(default = False, doc = "on RHEL-like hosts, enable EPEL, which has the server of OpenLDAP"),
)

def main(ctx):
    p = ctx.params
    hosts = [h for h in ctx.fleet.select(p.host)]
    if len(hosts) != 1:
        fail("openldap: %r selects %d hosts, not one" % (p.host, len(hosts)))
    h = hosts[0]
    read = lambda f: local.read(src = p.tls + "/" + f).out.content
    directory(h, ldap_settings(
        domain = p.domain, admin_password = p.admin_password, ca = read("ca.crt"), cert = read(h.name + ".crt"),
        key = secret("file:%s/%s.key" % (p.tls, h.name)), tree = tree(base_of(p.domain)), epel = p.epel,
    ))
