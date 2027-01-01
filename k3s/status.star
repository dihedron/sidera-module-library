"""Tells how a cluster of k3s is, and changes nothing.

  sidera course apply -f fleet.star k3s/status.star
"""

load("//k3s/ops.star", "members", "status")

REQUIRES = requires(sidera = "[0.18.0,)")

PARAMS = params(
    servers = param.string(default = "group:k3s-server", doc = "the servers: 1, 3 or 5 hosts"),
    agents = param.string(default = "group:k3s-agent", doc = "the agents; empty: none"),
)

def main(ctx):
    """Asks the cluster.

    Returns:
      dict: the nodes, the members of etcd, the newest snapshots and when certificates
        end, as status() of ops.star gives them.

    Fails:
      When no server answers.
    """
    servers, agents = members(ctx)
    return status(servers, agents)
