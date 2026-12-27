"""Deletes the machines of the cluster for good, with the database.

    sidera course apply -p nodes=nodes.yaml -p project=pg patroni-lxd/teardown.star

The LXD project and the network of the file go too, and the hosts in the fleet
file. The keys, the CAs and the passwords stay in secrets/: delete it by hand, or
keep it for a cluster made again.
"""

load("@op//local", "local")
load("//lxd-nodes/nodes.star", "connect", "read", "teardown", "unset")

REQUIRES = requires(sidera = "[0.18.0,)")

PARAMS = params(
    nodes = param.string(default = "nodes.yaml", doc = "the YAML file that describes the machines"),
    project = param.string(doc = "the LXD project of the file, to confirm"),
)

def main(ctx):
    """Deletes everything, once the name of the project confirms it.

    Fails:
      When project is not the one of the file, or something there is not of
      lxd-nodes; nothing is deleted then.
    """
    reader = lambda f: local.read(src = f).out.content
    spec = read(reader(ctx.params.nodes))
    if ctx.params.project != spec.project:
        fail("%s is about the project %s, not %s: nothing deleted" % (ctx.params.nodes, spec.project, ctx.params.project))
    teardown(connect(spec), spec)
    unset(spec, reader)
