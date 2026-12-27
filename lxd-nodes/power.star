"""Stops, starts or restarts a machine that lxd-nodes/main.star made, or, with
no node, says how each one is. A stop is as if the power was cut.

    sidera course apply -p project=shop lxd-nodes/power.star
    sidera course apply -p project=shop -p node=web-01 -p state=stopped lxd-nodes/power.star
"""

load("//lxd-nodes/nodes.star", "connect", "power", "states")

REQUIRES = requires(sidera = "[0.14.0,)")

PARAMS = params(
    project = param.string(doc = "the LXD project of the machines"),
    node = param.string(default = "", doc = "the machine; empty: change none"),
    state = param.string(enum = ["running", "stopped", "restarted"], default = "running", doc = "what it becomes"),
)

def main(ctx):
    p = ctx.params
    lx = connect(struct(project = p.project))
    if p.node:
        if p.state != "running":
            power(lx, p.node, "stopped")
        if p.state != "stopped":
            power(lx, p.node, "running")
    return states(lx)
