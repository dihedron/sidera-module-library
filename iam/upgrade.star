"""Moves Keycloak, OpenLDAP and PostgreSQL to newer versions.

  sidera course apply -f fleet.star -p domain=example.org iam/upgrade.star

One host at a time, but for a new minor release of Keycloak, which stops all of its
members and needs -p backup_taken=true: the course takes no backup.
"""

load("//iam/install.star", "some")
load("//iam/ops.star", "upgrade")
load("//keycloak/keycloak.star", "VERSION")

REQUIRES = requires(sidera = "[0.18.0,)")

PARAMS = params(
    ldap = param.string(default = "host:ldap1", doc = "the hosts of OpenLDAP; empty: leave it out"),
    keycloak = param.string(default = "host:kc1", doc = "the hosts of Keycloak; empty: leave it out"),
    db = param.string(default = "", doc = "the hosts of the PostgreSQL cluster that install.star made; empty: leave it out"),
    domain = param.string(doc = "the DNS domain of the directory"),
    keycloak_version = param.string(default = VERSION, doc = "the release of Keycloak to have"),
    keycloak_sha256 = param.string(default = "", doc = "SHA-256 of keycloak-VERSION.tar.gz; empty for a release that the module knows"),
    backup_taken = param.bool(default = False, doc = "there is a backup of Keycloak's database: an older minor release cannot read what a newer one wrote"),
)

def main(ctx):
    """Upgrades each part.

    Returns:
      dict: the versions, as upgrade() of ops.star gives them.

    Fails:
      When a part is not whole, or does not come back; the next ones stay as they are.
    """
    p = ctx.params
    return upgrade(some(ctx, p.ldap), some(ctx, p.keycloak), some(ctx, p.db), p.domain, p.keycloak_version, sha256 = p.keycloak_sha256, backup_taken = p.backup_taken)
