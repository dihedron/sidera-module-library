"""Removes etcd; the data stay unless told otherwise.

  sidera course apply -f fleet.star etcd/uninstall.star

etcd/install.star makes the same cluster again of the data that stay.
"""

load("//etcd/ops.star", "uninstall")

REQUIRES = requires(sidera = "[0.13.0,)")

PARAMS = params(
    hosts = param.string(default = "group:etcd", doc = "all the members of the cluster"),
    name = param.string(default = "etcd", doc = "the name of the cluster"),
    data = param.bool(default = False, doc = "delete the data, the certificates and the keys too, for good"),
    confirm = param.string(default = "", doc = "with data: the name of the cluster"),
)

def main(ctx):
    """Removes the software.

    Fails:
      When data is asked for without the name of the cluster in confirm; nothing is
      changed then.
    """
    p = ctx.params
    uninstall([h for h in ctx.fleet.select(p.hosts)], name = p.name, data = p.data, confirm = p.confirm)
