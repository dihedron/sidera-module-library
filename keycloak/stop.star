"""Takes a member out of the cluster of Keycloak.

  sidera course apply -f fleet.star -p node=kc2 keycloak/stop.star

rejoin.star brings it back. It stops the service, not the machine.
"""

load("//keycloak/ops.star", "stop")

REQUIRES = requires(sidera = "[0.18.0,)")

PARAMS = params(
    hosts = param.string(default = "group:kc", doc = "all the members of the cluster"),
    node = param.string(doc = "the member to stop"),
)

def main(ctx):
    """Stops the member.

    Returns:
      dict: how each member is now.

    Fails:
      When no other member serves; nothing is changed then.
    """
    return stop([h for h in ctx.fleet.select(ctx.params.hosts)], ctx.params.node)
