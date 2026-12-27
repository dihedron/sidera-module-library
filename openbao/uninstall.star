"""Removes OpenBao; the data stay unless told otherwise.

  sidera course apply -f fleet.star openbao/uninstall.star

openbao/install.star makes the same cluster again of the data that stay, and the
same key shares unseal it.
"""

load("//openbao/ops.star", "uninstall")

REQUIRES = requires(sidera = "[0.18.0,)")

PARAMS = params(
    hosts = param.string(default = "group:bao", doc = "all the members of the cluster"),
    name = param.string(default = "openbao", doc = "the name of the cluster"),
    data = param.bool(default = False, doc = "delete the data, the settings, the certificates and the keys on the hosts too, for good"),
    confirm = param.string(default = "", doc = "with data: the name of the cluster"),
)

def main(ctx):
    """Removes the software from every member.

    Fails:
      When data is asked for without the name of the cluster in confirm; nothing is
      changed then.
    """
    p = ctx.params
    uninstall([h for h in ctx.fleet.select(p.hosts)], name = p.name, data = p.data, confirm = p.confirm)
