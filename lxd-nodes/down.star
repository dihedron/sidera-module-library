"""Deletes machines that lxd-nodes/setup.star made, by name.

  sidera course apply -p project=shop -p 'delete=["web-01"]' lxd-nodes/down.star

The project, the pool and the network stay, and so do the disks of the machines,
unless volumes=true. teardown.star deletes everything.
"""

load("//lxd-nodes/nodes.star", "connect", "remove")

REQUIRES = requires(sidera = "[0.14.0,)")

PARAMS = params(
    project = param.string(doc = "the LXD project of the machines"),
    delete = param.list(of = "string", doc = "the names of the machines to delete"),
    volumes = param.bool(default = False, doc = "delete their disks too, with the data"),
)

def main(ctx):
    """Deletes the machines.

    Fails:
      When this module did not make one of them; nothing is deleted then.
    """
    p = ctx.params
    # The project alone tells which LXD to open: the file is not needed.
    remove(connect(struct(project = p.project)), p.delete, volumes = p.volumes)
