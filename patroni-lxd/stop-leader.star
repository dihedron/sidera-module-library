"""Cuts the power of the leader, and waits until another member leads.

    sidera course apply -f fleet.star -p project=shop patroni-lxd/stop-leader.star
"""

load("//lxd-nodes/nodes.star", "connect")
load("//patroni-lxd/ops.star", "stop_leader")

REQUIRES = requires(sidera = "[0.14.0,)")

PARAMS = params(
    project = param.string(doc = "the LXD project of the machines"),
    hosts = param.string(default = "group:db", doc = "the members of the cluster"),
    scope = param.string(default = "pg", doc = "the name of the cluster"),
)

def main(ctx):
    """Cuts the power of the leader.

    Returns:
      dict: the old leader and the new one, as stop_leader() of ops.star gives
        them.

    Fails:
      When the cluster would lose its majority; nothing is changed then.
    """
    p = ctx.params
    return stop_leader(connect(struct(project = p.project)), [h for h in ctx.fleet.select(p.hosts)], struct(scope = p.scope))
