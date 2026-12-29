"""Starts, stops or restarts a machine, or says how each one is.

  sidera course apply -p project=shop lxd-nodes/power.star
  sidera course apply -p project=shop -p node=web-01 -p state=stopped lxd-nodes/power.star

It works on the machines that lxd-nodes/setup.star made. Without a node it
changes nothing. stopped and restarted shut the machine down; off cuts its power,
as when a server fails.
"""

load("//lxd-nodes/nodes.star", "connect", "power", "remote", "states")

REQUIRES = requires(sidera = "[0.14.0,)")

PARAMS = params(
    project = param.string(doc = "the LXD project of the machines"),
    node = param.string(default = "", doc = "the machine; empty: change none"),
    state = param.string(enum = ["running", "stopped", "off", "restarted"], default = "running", doc = "what it becomes"),
    url = param.string(default = "", doc = "the address of LXD's API, such as https://10.0.0.5:8443; empty: the LXD of this machine"),
    tls = param.string(default = "secrets/lxd", doc = "with url: the directory with client.crt, client.key and server.crt"),
)

def main(ctx):
    """Changes the state of the machine, if one is given.

    Returns:
      map[string, string]: the state of each machine of the project in LXD, by name.

    Fails:
      When the project has no such machine.
    """
    p = ctx.params
    lx = connect(struct(project = p.project), **remote(p.url, p.tls))
    if p.node:
        if p.state == "restarted":
            power(lx, p.node, "stopped")
            power(lx, p.node, "running")
        else:
            power(lx, p.node, p.state)
    return states(lx)
