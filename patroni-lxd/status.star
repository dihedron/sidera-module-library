"""Says how each member of the cluster is, and its machine. Changes nothing.

    sidera course apply -f fleet.star -p project=shop patroni-lxd/status.star
"""

load("//lxd-nodes/nodes.star", "connect")
load("//patroni-lxd/ops.star", "status")

REQUIRES = requires(sidera = "[0.14.0,)")

PARAMS = params(
    project = param.string(doc = "the LXD project of the machines"),
    hosts = param.string(default = "group:db", doc = "the members of the cluster"),
    scope = param.string(default = "pg", doc = "the name of the cluster"),
)

def main(ctx):
    """Looks at the machines and at the cluster, and changes nothing.

    Returns:
      dict: how each member is, as status() of ops.star gives it.
    """
    p = ctx.params
    return status(connect(struct(project = p.project)), [h for h in ctx.fleet.select(p.hosts)], struct(scope = p.scope))
