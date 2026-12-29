"""Moves SPIRE to a newer release: the server first, then one agent after another.

  sidera course apply -f fleet.star -p version=1.17.0 spire-lxd/upgrade.star

Give the same version to install.star afterwards. A newer lxd-spiffe comes with
install.star, and its parameter plugin_version.
"""

load("//spire/ops.star", "upgrade")
load("//spire/spire.star", "pick")

REQUIRES = requires(sidera = "[0.18.0,)")

PARAMS = params(
    server = param.string(default = "group:spire-server", doc = "the host of the SPIRE Server"),
    agents = param.string(default = "not group:spire-server", doc = "the hosts with a SPIRE Agent"),
    version = param.string(doc = "the release of SPIRE to have, at most one minor version ahead"),
)

def main(ctx):
    """Upgrades the machines in turn.

    Returns:
      map[string, string]: by the name of the machine, the release it had.

    Fails:
      As upgrade() of the module spire: before anything changes when a machine cannot
      go to that release, and at the first one that does not come back.
    """
    p = ctx.params
    server, agents = pick(ctx.fleet, p.server, p.agents)
    return upgrade(server, agents, p.version)
