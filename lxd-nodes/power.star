"""Starts, stops or restarts a machine, or says how each one is.

  sidera course apply -p project=shop lxd-nodes/power.star
  sidera course apply -p project=shop -p node=web-01 -p state=stopped lxd-nodes/power.star

It works on the machines that lxd-nodes/setup.star made. Without a node it
changes nothing. A stop is as if the power was cut.
"""

load("//lxd-nodes/nodes.star", "connect", "power", "states")

REQUIRES = requires(sidera = "[0.14.0,)")

PARAMS = params(
    project = param.string(doc = "the LXD project of the machines"),
    node = param.string(default = "", doc = "the machine; empty: change none"),
    state = param.string(enum = ["running", "stopped", "restarted"], default = "running", doc = "what it becomes"),
)

def main(ctx):
    """Changes the state of the machine, if one is given.

    Returns:
      map[string, string]: the state of each machine of the project in LXD, by name.

    Fails:
      When the project has no such machine.
    """
    p = ctx.params
    lx = connect(struct(project = p.project))
    if p.node:
        # stopped and restarted cut the power; running and restarted then start it, which
        # changes nothing on a machine that runs.
        if p.state != "running":
            power(lx, p.node, "stopped")
        if p.state != "stopped":
            power(lx, p.node, "running")
    return states(lx)
