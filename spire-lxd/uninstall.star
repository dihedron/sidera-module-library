"""Removes SPIRE, its plugins and its identity in LXD; the CA and the entries stay.

  sidera course apply -f fleet.star -p url=https://10.0.0.5:8443 spire-lxd/uninstall.star

install.star makes the same trust domain again of what stays. teardown.star deletes
the machines too.
"""

load("@op//file", "file")
load("//lxd-nodes/nodes.star", "remote")
load("//spire-lxd/lxd.star", "DIR", "forget", "lxd_of", "reach", "unplugged")
load("//spire/ops.star", "config_of", "uninstall")
load("//spire/spire.star", "pick")

REQUIRES = requires(sidera = "[0.18.0,)")

PARAMS = params(
    server = param.string(default = "group:spire-server", doc = "the host of the SPIRE Server"),
    agents = param.string(default = "not group:spire-server", doc = "the hosts with a SPIRE Agent"),
    url = param.string(default = "", doc = "the address of LXD's API, such as https://10.0.0.5:8443; empty: the LXD of this machine"),
    tls = param.string(default = "secrets/lxd", doc = "with url: the directory with client.crt, client.key and server.crt"),
    identity = param.bool(default = True, doc = "delete the identity of the SPIRE Server from LXD; false: somebody else made it"),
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
    project = lxd_of(config_of(server, "spire-server")).project
    uninstall(server, agents, data = p.data, confirm = p.confirm)
    if p.identity and project:
        forget(reach(project, remote(p.url, p.tls)))
    # The key opens nothing any more. Another run makes a new one.
    file.absent(server, path = DIR, recurse = True, _become = True)
    unplugged(server, "lxd-server-plugin")
    join([spawn(unplugged, h, "lxd-agent-plugin") for h in agents])
