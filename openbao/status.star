"""Says which member of the cluster is active, and how each one is.

  sidera course apply -f fleet.star openbao/status.star

It changes nothing, and needs no token.
"""

load("//openbao/ops.star", "status")

REQUIRES = requires(sidera = "[0.18.0,)")

PARAMS = params(
    hosts = param.string(default = "group:bao", doc = "all the members of the cluster"),
)

def main(ctx):
    """Asks each member.

    Returns:
      dict: the active member and how each one is, as status() of ops.star gives them.
    """
    return status([h for h in ctx.fleet.select(ctx.params.hosts)])
