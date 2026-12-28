r"""Prepares the servers of a project, on OpenStack, from a YAML file.

  sidera course apply -p nodes=nodes.yaml openstack-nodes/setup.star

It makes an SSH key pair in secrets/, the network and the servers that are not
there, and fleet.star, for the courses that come later. It completes what is there,
and waits until every server can be used. A second run changes nothing. What the
YAML file may hold is in the manual. teardown.star takes it all away.
"""

load("@op//local", "local")
load("//openstack-nodes/nodes.star", "setup")

REQUIRES = requires(sidera = "[0.19.0,)")

PARAMS = params(
    nodes = param.string(default = "nodes.yaml", doc = "the YAML file that describes the servers"),
    key = param.string(default = "", doc = "a file of public keys, for the nodes with no keys of their own; empty: a pair is made in secrets"),
    secrets = param.string(default = "secrets", doc = "the directory of the key pair that is made"),
    fleet = param.string(default = "fleet.star", doc = "the fleet file to write; empty: none"),
    parallel = param.int(default = 4, doc = "how many servers are made at a time"),
)

def main(ctx):
    """Makes the key, the servers of the file and their fleet file.

    Returns:
      list[string]: the names of the servers.

    Fails:
      As setup() of nodes.star: when a file is not right, before anything is made.
    """
    p = ctx.params
    reader = lambda f: local.read(src = f).out.content
    return setup(ctx.fleet, reader, nodes = p.nodes, key = p.key, secrets = p.secrets, fleet_file = p.fleet, parallel = p.parallel).names()
