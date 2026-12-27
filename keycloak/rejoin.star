"""Brings a member back that stop.star took out.

  sidera course apply -f fleet.star -p node=kc2 keycloak/rejoin.star
"""

load("//keycloak/ops.star", "rejoin")

REQUIRES = requires(sidera = "[0.18.0,)")

PARAMS = params(
    hosts = param.string(default = "group:kc", doc = "all the members of the cluster"),
    node = param.string(doc = "the member to bring back"),
)

def main(ctx):
    """Starts the member, and waits until it serves with the others.

    Returns:
      dict: how each member is now.

    Fails:
      When it is not ready within three minutes, or a member cannot reach another.
    """
    return rejoin([h for h in ctx.fleet.select(ctx.params.hosts)], ctx.params.node)
