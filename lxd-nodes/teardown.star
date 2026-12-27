"""Deletes for good all that lxd-nodes/main.star made from a file, with the data.

  sidera course apply -p nodes=nodes.yaml -p project=shop lxd-nodes/teardown.star

That is the machines, their disks, the project and the network. The pool stays.
"""

load("@op//local", "local")
load("//lxd-nodes/nodes.star", "connect", "teardown", "read")

REQUIRES = requires(sidera = "[0.14.0,)")

PARAMS = params(
    nodes = param.string(doc = "the YAML file that describes the machines"),
    project = param.string(doc = "the LXD project of the file, to confirm"),
)

def main(ctx):
    """Deletes everything, once the name of the project confirms it.

    Fails:
      When project is not the one of the file, or something there is not of this
      module; nothing is deleted then.
    """
    spec = read(local.read(src = ctx.params.nodes).out.content)
    # The name is typed by hand: a wrong file must not delete the machines of another
    # project.
    if ctx.params.project != spec.project:
        fail("%s is about the project %s, not %s: nothing deleted" % (ctx.params.nodes, spec.project, ctx.params.project))
    teardown(connect(spec), spec)
