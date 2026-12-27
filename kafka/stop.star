"""Takes a member out of the cluster, the active controller too.

  sidera course apply -f fleet.star -p node=k2 kafka/stop.star     # or node=leader

rejoin.star brings it back. It stops the service, not the machine.
"""

load("//kafka/ops.star", "stop")

REQUIRES = requires(sidera = "[0.18.0,)")

PARAMS = params(
    hosts = param.string(default = "group:kafka", doc = "all the members of the cluster, in the order of install.star"),
    node = param.string(doc = "the member to stop; leader: the active controller"),
)

def main(ctx):
    """Stops the member, which hands over first.

    Returns:
      dict: the member that stopped, and the active controller now.

    Fails:
      When another member is out, or a partition lacks a replica; nothing is changed
      then.
    """
    return stop([h for h in ctx.fleet.select(ctx.params.hosts)], ctx.params.node)
