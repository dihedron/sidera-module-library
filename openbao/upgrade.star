"""Moves OpenBao to a newer release, one member at a time.

  sidera course apply -f fleet.star -p version=2.7.4 -p backup_taken=true \\
      -p 'unseal_keys=["env:K1", "env:K2", "env:K3"]' openbao/upgrade.star

A member that restarts is sealed. Without unseal_keys the course names each one,
and waits for half an hour until people have unsealed it. It takes no backup.
"""

load("//openbao/ops.star", "upgrade")

REQUIRES = requires(sidera = "[0.18.0,)")

PARAMS = params(
    hosts = param.string(default = "group:bao", doc = "all the members of the cluster"),
    version = param.string(doc = "the release to have"),
    unseal_keys = param.list(of = "string", default = [], doc = "references of the key shares, such as env:K1: at least the threshold; empty: people unseal"),
    backup_taken = param.bool(default = False, doc = "there is a backup: an older release may not read what a newer one wrote"),
)

def main(ctx):
    """Upgrades the members, the active one last.

    Returns:
      map[string, string]: by the name of the member, the release it runs.

    Fails:
      Without backup_taken, when the cluster is not whole, or for an older release;
      nothing is changed then. When a member does not come back; the next ones stay as
      they are.
    """
    p = ctx.params
    return upgrade([h for h in ctx.fleet.select(p.hosts)], p.version, [secret(k) for k in p.unseal_keys], backup_taken = p.backup_taken)
