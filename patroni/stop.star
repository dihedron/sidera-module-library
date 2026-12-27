"""Takes a member out of the cluster, the leader too, until rejoin.star.

  sidera course apply -f fleet.star -p node=db2 patroni/stop.star
  sidera course apply -f fleet.star -p node=leader patroni/stop.star

It stops the service, not the machine.
"""

load("//patroni/ops.star", "stop")

REQUIRES = requires(sidera = "[0.13.0,)")

PARAMS = params(
    hosts = param.string(default = "group:db", doc = "all the members of the cluster"),
    scope = param.string(default = "pg", doc = "the name of the cluster"),
    node = param.string(doc = "the member to stop; leader: the one that leads now"),
)

def main(ctx):
    """Stops the member, after another one took the lead if it had it.

    Returns:
      dict: the member that is stopped and the leader, as stop() of ops.star gives
        them.

    Fails:
      When less than a majority of the members would work without it; nothing is
      changed then.
    """
    p = ctx.params
    return stop([h for h in ctx.fleet.select(p.hosts)], struct(scope = p.scope), p.node)
