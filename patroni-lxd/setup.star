"""Makes the machines of the cluster, their SSH key and the fleet file.

    sidera course apply -p nodes=nodes.yaml patroni-lxd/setup.star

install.star does this too, so this course is for a look at the machines first.
"""

load("@op//local", "local")
load("//lxd-nodes/nodes.star", "setup")

REQUIRES = requires(sidera = "[0.18.0,)")

PARAMS = params(
    nodes = param.string(default = "nodes.yaml", doc = "the YAML file that describes the machines; nodes.yaml of this module is an example"),
)

def main(ctx):
    """Prepares the machines; a second run changes nothing.

    Returns:
      list[string]: the names of the machines.

    Fails:
      As setup() of lxd-nodes: when the file is not right, before anything is made.
    """
    return setup(ctx.fleet, lambda f: local.read(src = f).out.content, nodes = ctx.params.nodes).names()
