"""Says how the directory, the database and Keycloak are.

  sidera course apply -f fleet.star -p domain=example.org iam/status.star

It changes nothing, and needs no password.
"""

load("//iam/install.star", "some")
load("//iam/ops.star", "status")

REQUIRES = requires(sidera = "[0.18.0,)")

PARAMS = params(
    ldap = param.string(default = "host:ldap1", doc = "the hosts of OpenLDAP; empty: leave it out"),
    keycloak = param.string(default = "host:kc1", doc = "the hosts of Keycloak; empty: leave it out"),
    db = param.string(default = "", doc = "the hosts of the PostgreSQL cluster that install.star made; empty: leave it out"),
    domain = param.string(doc = "the DNS domain of the directory"),
)

def main(ctx):
    """Asks each part.

    Returns:
      dict: how each one is, as status() of ops.star gives it.

    Fails:
      When a selection finds no host.
    """
    p = ctx.params
    return status(some(ctx, p.ldap), some(ctx, p.keycloak), some(ctx, p.db), p.domain)
