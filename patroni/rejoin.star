"""Brings a member back into the cluster, and waits until it has caught up.

  sidera course apply -f fleet.star -p node=db2 patroni/rejoin.star
"""

load("//patroni/ops.star", "rejoin")

REQUIRES = requires(sidera = "[0.13.0,)")

PARAMS = params(
    hosts = param.string(default = "group:db", doc = "all the members of the cluster"),
    scope = param.string(default = "pg", doc = "the name of the cluster"),
    node = param.string(doc = "the member to bring back"),
    reinit = param.bool(default = False, doc = "delete its copy of the database, and copy that of the leader again"),
)

def main(ctx):
    """Starts the member, and waits for it.

    Returns:
      dict: the leader and the members, as rejoin() of ops.star gives them.

    Fails:
      When the member has not caught up after four minutes.
    """
    p = ctx.params
    return rejoin([h for h in ctx.fleet.select(p.hosts)], struct(scope = p.scope), p.node, reinit = p.reinit)
