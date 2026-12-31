"""Moves a cluster of k3s to a newer release, one node after another.

  sidera course apply -f fleet.star -p version=1.37.4 k3s/upgrade.star

It takes a snapshot of etcd first, or copies SQLite. A run that broke off goes on
where it was.
"""

load("//k3s/ops.star", "hashed", "members", "upgrade")

REQUIRES = requires(sidera = "[0.18.0,)")

PARAMS = params(
    servers = param.string(default = "group:k3s-server", doc = "the servers: 1, 3 or 5 hosts"),
    agents = param.string(default = "group:k3s-agent", doc = "the agents; empty: none"),
    version = param.string(doc = "the release to have, one minor version ahead at most"),
    hashes = param.list(of = "string", default = [], doc = "for a release that the module does not know: amd64=SHA256, arm64=SHA256, and amd64-images=SHA256 where the images were brought"),
    drain = param.bool(default = False, doc = "move the workloads of each node away first"),
    at_once = param.int(default = 1, doc = "how many agents at a time"),
)

def main(ctx):
    """Upgrades the servers in turn, then the agents.

    Returns:
      map[string, string]: the version of each node.

    Fails:
      When a node is not ready, or k3s cannot go to that version; nothing is changed
      then. When a node does not come back; the next ones stay as they are.
    """
    p = ctx.params
    servers, agents = members(ctx)
    return upgrade(servers, agents, p.version, hashes = hashed(p.hashes), drain = p.drain, at_once = p.at_once)
