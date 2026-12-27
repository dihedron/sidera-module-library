"""Moves Keycloak to a newer release.

  sidera course apply -f fleet.star -p version=26.8.4 keycloak/upgrade.star

Within a minor release one member is replaced after another. A new minor release
stops them all for a while, and needs -p backup_taken=true: the course takes no
backup of the database.
"""

load("//keycloak/ops.star", "upgrade")

REQUIRES = requires(sidera = "[0.18.0,)")

PARAMS = params(
    hosts = param.string(default = "group:kc", doc = "the host, or all the members of the cluster"),
    version = param.string(doc = "the release to have"),
    sha256 = param.string(default = "", doc = "SHA-256 of keycloak-VERSION.tar.gz; empty for a release that the module knows"),
    backup_taken = param.bool(default = False, doc = "there is a backup of the database: an older minor release cannot read what a newer one wrote"),
)

def main(ctx):
    """Upgrades the hosts.

    Returns:
      map[string, string]: by the name of the host, the release it has.

    Fails:
      When a host does not serve, or there is no backup for a new minor release;
      nothing is changed then. When one does not come back; the next ones stay as they
      are.
    """
    p = ctx.params
    return upgrade([h for h in ctx.fleet.select(p.hosts)], p.version, sha256 = p.sha256, backup_taken = p.backup_taken)
