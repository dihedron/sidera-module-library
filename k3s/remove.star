"""Takes a node out of a cluster of k3s for good, and k3s off the host.

  sidera course apply -f fleet.star -p node=k5 k3s/remove.star

The node's own volumes (local-path) are lost. Take the host out of the group
afterwards, or the next install.star brings it back.
"""

load("//k3s/ops.star", "members", "remove")

REQUIRES = requires(sidera = "[0.18.0,)")

PARAMS = params(
    servers = param.string(default = "group:k3s-server", doc = "the servers: 1, 3 or 5 hosts"),
    agents = param.string(default = "group:k3s-agent", doc = "the agents; empty: none"),
    node = param.string(doc = "the node to remove"),
    gone = param.bool(default = False, doc = "the host is dead: the cluster forgets it, and nothing is asked of it"),
)

def main(ctx):
    """Removes the node.

    Returns:
      dict: how the others are now.

    Fails:
      When the cluster cannot do without the node; nothing is changed then.
    """
    servers, agents = members(ctx)
    return remove(servers, agents, ctx.params.node, gone = ctx.params.gone)
