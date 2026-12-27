"""Deletes machines that lxd-nodes/main.star made, by name; with volumes=true
their disks too. The project, the pool and the network stay.

    sidera course apply -p project=shop -p 'delete=["web-01"]' lxd-nodes/down.star
"""

load("//lxd-nodes/nodes.star", "connect", "remove")

REQUIRES = requires(sidera = "[0.14.0,)")

PARAMS = params(
    project = param.string(doc = "the LXD project of the machines"),
    delete = param.list(of = "string", doc = "the names of the machines to delete"),
    volumes = param.bool(default = False, doc = "delete their disks too, with the data"),
)

def main(ctx):
    p = ctx.params
    remove(connect(struct(project = p.project)), p.delete, volumes = p.volumes)
