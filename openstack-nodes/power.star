"""Starts a server, stops it or puts it aside, or says how each one is.

  sidera course apply openstack-nodes/power.star
  sidera course apply -p node=web-01 -p state=stopped openstack-nodes/power.star

It works on the servers that openstack-nodes/setup.star made. Without a node it
changes nothing. stopped and restarted shut the server down; off cuts its power, as
when a server fails; paused freezes it, and shelved frees its host.
"""

load("@op//local", "local")
load("//openstack-nodes/nodes.star", "connect", "power", "read", "states")

REQUIRES = requires(sidera = "[0.19.0,)")

PARAMS = params(
    nodes = param.string(default = "nodes.yaml", doc = "the YAML file that describes the servers"),
    node = param.string(default = "", doc = "the server; empty: change none"),
    state = param.string(enum = ["running", "stopped", "off", "restarted", "paused", "shelved"], default = "running", doc = "what it becomes"),
)

def main(ctx):
    """Changes the state of the server, if one is given.

    Returns:
      map[string, string]: the state of each server of the file in Nova, by name.

    Fails:
      When the file has made no such server.
    """
    p = ctx.params
    spec = read(local.read(src = p.nodes).out.content)
    os = connect(spec)
    if p.node:
        if p.state == "restarted":
            power(os, spec, p.node, "stopped")
            power(os, spec, p.node, "running")
        else:
            power(os, spec, p.node, p.state)
    return states(os, spec)
