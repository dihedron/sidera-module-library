"""Removes k3s from all hosts; the data stay unless told otherwise.

  sidera course apply -f fleet.star k3s/uninstall.star

All containers stop. k3s/install.star makes the same cluster again of the data that
stay.
"""

load("//k3s/ops.star", "members", "uninstall")

REQUIRES = requires(sidera = "[0.18.0,)")

PARAMS = params(
    servers = param.string(default = "group:k3s-server", doc = "the servers: 1, 3 or 5 hosts"),
    agents = param.string(default = "group:k3s-agent", doc = "the agents; empty: none"),
    name = param.string(default = "k3s", doc = "the name of the cluster"),
    data = param.bool(default = False, doc = "delete the data, the volumes and the snapshots too, for good"),
    confirm = param.string(default = "", doc = "with data: the name of the cluster"),
)

def main(ctx):
    """Removes the software.

    Fails:
      When data is asked for without the name of the cluster in confirm; nothing is
      changed then.
    """
    p = ctx.params
    servers, agents = members(ctx)
    uninstall(servers, agents, name = p.name, data = p.data, confirm = p.confirm)
