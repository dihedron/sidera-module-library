"""Starts a member, stopping it first if it runs, and waits for the cluster.

    sidera course apply -f fleet.star -p project=shop -p node=pg1 patroni-lxd/restart.star
"""

load("//lxd-nodes/nodes.star", "connect")
load("//patroni-lxd/ops.star", "restart")

REQUIRES = requires(sidera = "[0.14.0,)")

PARAMS = params(
    project = param.string(doc = "the LXD project of the machines"),
    hosts = param.string(default = "group:db", doc = "the members of the cluster"),
    scope = param.string(default = "pg", doc = "the name of the cluster"),
    node = param.string(doc = "the member to restart"),
)

def main(ctx):
    """Restarts the member.

    Returns:
      optional[string]: the name of the leader, or None while other members are down,
        as restart() of ops.star gives it.

    Fails:
      When the cluster would lose its majority; nothing is changed then.
    """
    p = ctx.params
    return restart(connect(struct(project = p.project)), [h for h in ctx.fleet.select(p.hosts)], struct(scope = p.scope), p.node)
