r"""Prepares the machines of a project, on LXD, from a YAML file.

  sidera course apply -p nodes=nodes.yaml lxd-nodes/setup.star

It makes an SSH key pair in secrets/, the machines that are not there, and
fleet.star, for the courses that come later. It completes what is there, and
waits until every machine accepts SSH. A second run changes nothing. What the
YAML file may hold is in the manual. teardown.star takes it all away.
"""

load("@op//local", "local")
load("//lxd-nodes/nodes.star", "remote", "setup")

REQUIRES = requires(sidera = "[0.18.0,)")

PARAMS = params(
    nodes = param.string(default = "nodes.yaml", doc = "the YAML file that describes the machines"),
    key = param.string(default = "", doc = "a file of public keys, for the nodes with no keys of their own; empty: a pair is made in secrets"),
    secrets = param.string(default = "secrets", doc = "the directory of the key pair that is made"),
    fleet = param.string(default = "fleet.star", doc = "the fleet file to write; empty: none"),
    restart = param.bool(default = False, doc = "restart the machines whose changes need it"),
    parallel = param.int(default = 2, doc = "how many machines are made at a time"),
    url = param.string(default = "", doc = "the address of LXD's API, such as https://10.0.0.5:8443; empty: the LXD of this machine"),
    tls = param.string(default = "secrets/lxd", doc = "with url: the directory with client.crt, client.key and server.crt"),
)

def main(ctx):
    """Makes the key, the machines of the file and their fleet file.

    Returns:
      list[string]: the names of the machines.

    Fails:
      As setup() of nodes.star: when a file is not right, before anything is made.
    """
    p = ctx.params
    reader = lambda f: local.read(src = f).out.content
    return setup(ctx.fleet, reader, nodes = p.nodes, key = p.key, secrets = p.secrets, fleet_file = p.fleet, restart = p.restart, parallel = p.parallel, lxd_args = remote(p.url, p.tls)).names()
