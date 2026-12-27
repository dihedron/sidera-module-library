"""Takes a member out of the cluster, the active one too.

  sidera course apply -f fleet.star -p node=bao2 openbao/stop.star     # or node=leader

rejoin.star brings it back. It stops the service, not the machine.
"""

load("//openbao/ops.star", "stop")

REQUIRES = requires(sidera = "[0.18.0,)")

PARAMS = params(
    hosts = param.string(default = "group:bao", doc = "all the members of the cluster"),
    node = param.string(doc = "the member to stop; leader: the active one"),
)

def main(ctx):
    """Stops the member, and waits for another active one if it was that.

    Returns:
      dict: the member that is stopped, and the active one now.

    Fails:
      When less than a majority of the members would work without it; nothing is
      changed then.
    """
    return stop([h for h in ctx.fleet.select(ctx.params.hosts)], ctx.params.node)
