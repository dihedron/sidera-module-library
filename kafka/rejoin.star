"""Brings back a member that stop.star took out.

  sidera course apply -f fleet.star -p node=k2 kafka/rejoin.star
"""

load("//kafka/ops.star", "rejoin")

REQUIRES = requires(sidera = "[0.18.0,)")

PARAMS = params(
    hosts = param.string(default = "group:kafka", doc = "all the members of the cluster, in the order of install.star"),
    node = param.string(doc = "the member to bring back"),
)

def main(ctx):
    """Starts the member, and waits until it has every record.

    Returns:
      dict: the state of the cluster, as status() of ops.star gives it.

    Fails:
      When the member does not catch up within ten minutes.
    """
    return rejoin([h for h in ctx.fleet.select(ctx.params.hosts)], ctx.params.node)
