"""Says how the SPIRE Server and each agent are.

  sidera course apply -f fleet.star spire/status.star

It changes nothing.
"""

load("//spire/ops.star", "status")
load("//spire/spire.star", "pick")

REQUIRES = requires(sidera = "[0.18.0,)")

PARAMS = params(
    server = param.string(default = "group:spire-server", doc = "the host of the SPIRE Server"),
    agents = param.string(default = "group:spire-agent", doc = "the hosts with a SPIRE Agent"),
)

def main(ctx):
    """Asks the server and the agents.

    Returns:
      dict: the trust domain, the server, the agents and what the server knows of
        them, as status() of ops.star gives them.
    """
    p = ctx.params
    server, agents = pick(ctx.fleet, p.server, p.agents)
    return status(server, agents)
