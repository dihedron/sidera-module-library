"""Says which member of the cluster leads, and how each of them is.

  sidera course apply -f fleet.star patroni/status.star
"""

load("//patroni/ops.star", "status")

REQUIRES = requires(sidera = "[0.13.0,)")

PARAMS = params(
    hosts = param.string(default = "group:db", doc = "all the members of the cluster"),
    scope = param.string(default = "pg", doc = "the name of the cluster"),
)

def main(ctx):
    """Looks at the cluster, and changes nothing.

    Returns:
      dict: the leader and the members, as status() of ops.star gives them.
    """
    p = ctx.params
    return status([h for h in ctx.fleet.select(p.hosts)], struct(scope = p.scope))
