"""Takes a node out of a cluster of k3s for a while.

  sidera course apply -f fleet.star -p node=k2 k3s/stop.star

Its workloads move to other nodes, and k3s stops with all its containers. The machine
goes on. rejoin.star brings the node back.
"""

load("//k3s/ops.star", "members", "stop")

REQUIRES = requires(sidera = "[0.18.0,)")

PARAMS = params(
    servers = param.string(default = "group:k3s-server", doc = "the servers: 1, 3 or 5 hosts"),
    agents = param.string(default = "group:k3s-agent", doc = "the agents; empty: none"),
    node = param.string(doc = "the node to stop"),
)

def main(ctx):
    """Stops the node.

    Returns:
      dict: how the cluster is now.

    Fails:
      When the cluster cannot do without the node; nothing is changed then.
    """
    servers, agents = members(ctx)
    return stop(servers, agents, ctx.params.node)
