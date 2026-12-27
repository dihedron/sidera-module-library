r"""Makes an OpenLDAP directory on the hosts of the fleet.

  sidera course apply -f fleet.star -p hosts=group:ldap -p tls=pki \
      -p domain=example.org -p admin_password=env:LDAP_ADMIN openldap/install.star

tls is a directory of the project with ca.crt, and NAME.crt and NAME.key for
each host. The administrator is cn=admin of the domain's base. The directory
starts empty but for ou=people, ou=groups and ou=services. A second run changes
nothing. openldap.star does the work.
"""

load("@op//local", "local")
load("//openldap/openldap.star", "base_of", "directory", "ldap_settings", "tree")

REQUIRES = requires(sidera = "[0.13.0,)")

PARAMS = params(
    hosts = param.string(default = "group:ldap", doc = "the hosts: 1, 2 or 3; add a new one at the end"),
    tls = param.string(doc = "directory of the project with ca.crt, NAME.crt and NAME.key"),
    domain = param.string(doc = "the DNS domain of the directory, which gives its base DN"),
    admin_password = param.secret(doc = "password of cn=admin"),
    replicator_password = param.secret(default = "env:LDAP_REPLICATOR", doc = "password the hosts read each other with; used with several hosts"),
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
    directory(hosts, ldap_settings(
        domain = p.domain, admin_password = p.admin_password, replicator_password = p.replicator_password, ca = read("ca.crt"),
        certs = {h.name: read(h.name + ".crt") for h in hosts}, keys = {h.name: secret("file:%s/%s.key" % (p.tls, h.name)) for h in hosts},
        tree = tree(base_of(p.domain)), epel = p.epel,
    ))
