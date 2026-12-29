"""Deletes servers that openstack-nodes/setup.star made, by name.

  sidera course apply -p 'delete=["web-01"]' openstack-nodes/down.star

The network stays, and so do the disks of the servers, unless volumes=true.
teardown.star deletes everything.
"""

load("@op//local", "local")
load("//openstack-nodes/nodes.star", "connect", "read", "remove")

REQUIRES = requires(sidera = "[0.19.0,)")

PARAMS = params(
    nodes = param.string(default = "nodes.yaml", doc = "the YAML file that describes the servers"),
    delete = param.list(of = "string", doc = "the names of the servers to delete"),
    volumes = param.bool(default = False, doc = "delete their disks too, with the data"),
)

def main(ctx):
    """Deletes the servers.

    Fails:
      When a server of one of the names is not of this file.
    """
    p = ctx.params
    spec = read(local.read(src = p.nodes).out.content)
    remove(connect(spec), spec, p.delete, volumes = p.volumes)
