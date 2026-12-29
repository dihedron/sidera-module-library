"""Moves SPIRE to a newer release: the server first, then one agent after another.

  sidera course apply -f fleet.star -p version=1.17.0 spire/upgrade.star
"""

load("//spire/ops.star", "upgrade")
load("//spire/spire.star", "pick")

REQUIRES = requires(sidera = "[0.18.0,)")

PARAMS = params(
    server = param.string(default = "group:spire-server", doc = "the host of the SPIRE Server"),
    agents = param.string(default = "group:spire-agent", doc = "the hosts with a SPIRE Agent"),
    version = param.string(doc = "the release of SPIRE to have, at most one minor version ahead"),
)

def main(ctx):
    """Upgrades the hosts in turn.

    Returns:
      map[string, string]: by the name of the host, the release it had.

    Fails:
      As upgrade() of ops.star: before anything changes when a host cannot go to that
      release, and at the first host that does not come back.
    """
    p = ctx.params
    server, agents = pick(ctx.fleet, p.server, p.agents)
    return upgrade(server, agents, p.version)
