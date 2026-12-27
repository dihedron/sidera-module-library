"""Moves PostgreSQL and Patroni to newer minor versions, one member at a time.

  sidera course apply -f fleet.star -p pg_version=17.12 patroni/upgrade.star

It takes no backup. etcd/upgrade.star upgrades etcd.
"""

load("//patroni/ops.star", "upgrade")

REQUIRES = requires(sidera = "[0.13.0,)")

PARAMS = params(
    hosts = param.string(default = "group:db", doc = "all the members of the cluster"),
    scope = param.string(default = "pg", doc = "the name of the cluster"),
    pg_major = param.string(default = "17", doc = "the major version of PostgreSQL"),
    pg_version = param.string(default = "", doc = "the version of PostgreSQL, such as 17.12; empty: the newest"),
    patroni_version = param.string(default = "", doc = "the version of Patroni; empty: the newest"),
)

def main(ctx):
    """Upgrades the standbys, then the leader, once another one leads.

    Returns:
      dict: the leader and the versions, as upgrade() of ops.star gives them.

    Fails:
      When the cluster is not whole, or for an older version; nothing is changed
      then. When a member does not come back; the next ones stay as they are.
    """
    p = ctx.params
    return upgrade([h for h in ctx.fleet.select(p.hosts)], struct(scope = p.scope, pg_major = p.pg_major), pg_version = p.pg_version, patroni_version = p.patroni_version)
