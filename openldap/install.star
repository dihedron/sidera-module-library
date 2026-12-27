r"""Makes an OpenLDAP directory on the hosts of the fleet.

  sidera course apply -f fleet.star -p domain=example.org openldap/install.star

It makes the certificates and the passwords: they are in secrets/openldap-DOMAIN,
that of the administrator, cn=admin of the domain's base, in admin.password. Each
host keeps a key of its own. With -p tls=pki it takes your certificates: pki is a
directory of the project with ca.crt, and NAME.crt and NAME.key for each host. The directory
starts empty but for ou=people, ou=groups and ou=services. A second run changes
nothing. openldap.star does the work.
"""

load("@op//local", "local")
load("//openldap/openldap.star", "base_of", "directory", "ldap_settings", "tree")

REQUIRES = requires(sidera = "[0.18.0,)")

# What a password parameter has when none is given: it names no file.
MADE = "file:made-by-the-course"

PARAMS = params(
    hosts = param.string(default = "group:ldap", doc = "the hosts: 1, 2 or 3; add a new one at the end"),
    tls = param.string(default = "", doc = "directory of the project with ca.crt, NAME.crt and NAME.key; empty: the course makes them"),
    secrets = param.string(default = "secrets", doc = "the directory of the project for what the course makes"),
    domain = param.string(doc = "the DNS domain of the directory, which gives its base DN"),
    admin_password = param.secret(default = MADE, doc = "password of cn=admin; left out: one is made"),
    replicator_password = param.secret(default = MADE, doc = "password the hosts read each other with; left out: one is made, for several hosts"),
    epel = param.bool(default = False, doc = "on RHEL-like hosts, enable EPEL, which has the server of OpenLDAP"),
)

def main(ctx):
    """Makes the directory, or brings it to the parameters.

    Fails:
      As directory() of openldap.star.
    """
    if ctx.fleet.limit:
        fail("openldap: --limit would set up a member of a cluster as if it were alone: name the hosts in the parameters")
    p = ctx.params
    hosts = [h for h in ctx.fleet.select(p.hosts)]
    # Certificates go as their text; a key as a reference, which only the operation
    # that writes it reads.
    read = lambda f: local.read(src = p.tls + "/" + f).out.content
    given = dict(
        ca = read("ca.crt"),
        certs = {h.name: read(h.name + ".crt") for h in hosts},
        keys = {h.name: secret("file:%s/%s.key" % (p.tls, h.name)) for h in hosts},
    ) if p.tls else {}
    given_password = lambda s: None if s.ref == MADE else s
    directory(hosts, ldap_settings(
        domain = p.domain, admin_password = given_password(p.admin_password), replicator_password = given_password(p.replicator_password),
        tree = tree(base_of(p.domain)), epel = p.epel, secrets = p.secrets, **given
    ))
