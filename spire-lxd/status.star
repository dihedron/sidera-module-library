"""Says how the SPIRE Server and each agent are, and who each agent is.

  sidera course apply -f fleet.star -p url=https://10.0.0.5:8443 spire-lxd/status.star

It changes nothing.
"""

load("//lxd-nodes/nodes.star", "remote")
load("//spire-lxd/lxd.star", "lxd_of", "reach", "uuids")
load("//spire/ops.star", "config_of", "status")
load("//spire/spire.star", "pick")

REQUIRES = requires(sidera = "[0.18.0,)")

PARAMS = params(
    server = param.string(default = "group:spire-server", doc = "the host of the SPIRE Server"),
    agents = param.string(default = "not group:spire-server", doc = "the hosts with a SPIRE Agent"),
    url = param.string(default = "", doc = "the address of LXD's API, such as https://10.0.0.5:8443; empty: the LXD of this machine"),
    tls = param.string(default = "secrets/lxd", doc = "with url: the directory with client.crt, client.key and server.crt"),
)

def main(ctx):
    """Asks the server, the agents and LXD.

    Returns:
      dict: trust_domain; server, with version and ready; and agents, by the name of
        the machine, each with version, ready, id, attested, selectors, expires and
        banned. An agent that is not attested has no selectors.

    Fails:
      When the server was not made by this module, or LXD has no such machine.
    """
    p = ctx.params
    server, agents = pick(ctx.fleet, p.server, p.agents)
    out = status(server, agents)
    at = lxd_of(config_of(server, "spire-server"))
    if not at.project:
        fail("spire-lxd: %s has no SPIRE Server of this module" % server.name)
    ids = uuids(reach(at.project, remote(p.url, p.tls)), agents)
    known, said = out["attested"], {}
    for name in ids:
        id = "spiffe://%s/spire/agent/lxd_iid/%s/%s" % (out["trust_domain"], at.server_id, ids[name])
        said[name] = dict(out["agents"][name], id = id, attested = id in known, **known.get(id, {}))
    return {"trust_domain": out["trust_domain"], "server": out["server"], "agents": said}
