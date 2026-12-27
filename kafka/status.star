"""Says which member is the active controller, and how each of them is.

  sidera course apply -f fleet.star kafka/status.star

It changes nothing.
"""

load("//kafka/ops.star", "status")

REQUIRES = requires(sidera = "[0.18.0,)")

PARAMS = params(
    hosts = param.string(default = "group:kafka", doc = "all the members of the cluster, in the order of install.star"),
)

def main(ctx):
    """Asks the cluster.

    Returns:
      dict: the active controller, the state of each member, and how many partitions
      lack a replica, as status() of ops.star gives them.
    """
    return status([h for h in ctx.fleet.select(ctx.params.hosts)])
