"""Removes SPIRE; the CA, the entries and the configuration stay unless told otherwise.

  sidera course apply -f fleet.star spire/uninstall.star

install.star makes the same trust domain again of what stays.
"""

load("//spire/ops.star", "uninstall")
load("//spire/spire.star", "pick")

REQUIRES = requires(sidera = "[0.18.0,)")

PARAMS = params(
    server = param.string(default = "group:spire-server", doc = "the host of the SPIRE Server"),
    agents = param.string(default = "group:spire-agent", doc = "the hosts with a SPIRE Agent"),
    data = param.bool(default = False, doc = "delete the configuration, the CA, the keys and the entries too, for good"),
    confirm = param.string(default = "", doc = "with data: the name of the trust domain"),
)

def main(ctx):
    """Removes the software.

    Fails:
      When data is asked for without the name of the trust domain in confirm; nothing
      is changed then.
    """
    p = ctx.params
    server, agents = pick(ctx.fleet, p.server, p.agents)
    uninstall(server, agents, data = p.data, confirm = p.confirm)
