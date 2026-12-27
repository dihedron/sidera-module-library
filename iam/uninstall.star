"""Removes Keycloak, its database and OpenLDAP; the data stay unless told otherwise.

  sidera course apply -f fleet.star -p domain=example.org iam/uninstall.star

iam/install.star makes the same service again of the data that stay.
"""

load("//iam/install.star", "some")
load("//iam/ops.star", "uninstall")

REQUIRES = requires(sidera = "[0.18.0,)")

PARAMS = params(
    ldap = param.string(default = "host:ldap1", doc = "the hosts of OpenLDAP; empty: leave it out"),
    keycloak = param.string(default = "host:kc1", doc = "the hosts of Keycloak; empty: leave it out"),
    db = param.string(default = "", doc = "the hosts of the PostgreSQL cluster that install.star made; empty: leave it out"),
    domain = param.string(doc = "the DNS domain of the directory"),
    data = param.bool(default = False, doc = "delete the people, the databases, the settings, the certificates and the keys on the hosts too, for good"),
    confirm = param.string(default = "", doc = "with data: the domain"),
)

def main(ctx):
    """Removes the software from every host.

    Fails:
      When data is asked for without the domain in confirm; nothing is changed then.
    """
    p = ctx.params
    uninstall(some(ctx, p.ldap), some(ctx, p.keycloak), some(ctx, p.db), p.domain, data = p.data, confirm = p.confirm)
