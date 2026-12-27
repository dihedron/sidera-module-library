"""Moves etcd to a newer version, one member at a time and the leader last.

  sidera course apply -f fleet.star -p version=3.6.18 etcd/upgrade.star
"""

load("//etcd/ops.star", "upgrade")

REQUIRES = requires(sidera = "[0.13.0,)")

PARAMS = params(
    hosts = param.string(default = "group:etcd", doc = "all the members of the cluster"),
    version = param.string(doc = "the release of etcd to have"),
    backup_taken = param.bool(default = False, doc = "for a new minor version: a backup is there"),
)

def main(ctx):
    """Upgrades the members in turn.

    Returns:
      map[string, string]: the version of each member, as upgrade() of ops.star gives
        it.

    Fails:
      When the cluster is not whole, or etcd cannot go to that version; nothing is
      changed then. When a member does not come back; the next ones stay as they are.
    """
    p = ctx.params
    return upgrade([h for h in ctx.fleet.select(p.hosts)], p.version, backup_taken = p.backup_taken)
