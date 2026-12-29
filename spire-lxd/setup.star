"""Makes the machines of the trust domain, their SSH key and the fleet file.

  sidera course apply -p nodes=nodes.yaml -p url=https://10.0.0.5:8443 spire-lxd/setup.star

install.star does this too, so this course is for a look at the machines first.
"""

load("@op//local", "local")
load("//lxd-nodes/nodes.star", "remote", "setup")

REQUIRES = requires(sidera = "[0.18.0,)")

PARAMS = params(
    nodes = param.string(default = "nodes.yaml", doc = "the YAML file that describes the machines; nodes.yaml of this module is an example"),
    url = param.string(default = "", doc = "the address of LXD's API, such as https://10.0.0.5:8443; empty: the LXD of this machine"),
    tls = param.string(default = "secrets/lxd", doc = "with url: the directory with client.crt, client.key and server.crt"),
)

def main(ctx):
    """Prepares the machines; a second run changes nothing.

    Returns:
      list[string]: the names of the machines.

    Fails:
      As setup() of lxd-nodes: when the file is not right, before anything is made.
    """
    p = ctx.params
    return setup(ctx.fleet, lambda f: local.read(src = f).out.content, nodes = p.nodes, lxd_args = remote(p.url, p.tls)).names()
