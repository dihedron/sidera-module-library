"""Brings a node back that stop.star took out.

  sidera course apply -f fleet.star -p node=k2 k3s/rejoin.star
"""

load("//k3s/ops.star", "members", "rejoin")

REQUIRES = requires(sidera = "[0.18.0,)")

PARAMS = params(
    servers = param.string(default = "group:k3s-server", doc = "the servers: 1, 3 or 5 hosts"),
    agents = param.string(default = "group:k3s-agent", doc = "the agents; empty: none"),
    node = param.string(doc = "the node to bring back"),
)

def main(ctx):
    """Starts the node, waits until it is ready, and lets workloads onto it.

    Returns:
      dict: how the cluster is now.

    Fails:
      When it is not ready within five minutes.
    """
    servers, agents = members(ctx)
    return rejoin(servers, agents, ctx.params.node)
