"""Proves that a cluster of Patroni survives a stop and the restart of each host.

  sidera course apply -f fleet.star -p hosts=group:db patroni/drill.star

It stops the leader, waits for another one, and takes the first back; then it
restarts every host in turn, whose services must start by themselves. Clients see
the cluster fail over: for a test cluster, or in a maintenance window.
"""

load("@op//service", "service")
load("@op//system", "system")
load("//patroni/cluster.star", "leader", "ready")

REQUIRES = requires(sidera = "[0.13.0,)")

PARAMS = params(
    hosts = param.string(doc = "the members of the cluster"),
    scope = param.string(default = "pg", doc = "the name of the cluster"),
)

def main(ctx):
    """Runs the drill on the hosts of the parameters.

    Returns:
      map[string, string]: the leaders, as drill() gives them.

    Fails:
      As drill().
    """
    return drill([h for h in ctx.fleet.select(ctx.params.hosts)], struct(scope = ctx.params.scope))

def drill(hosts, s):
    """Stops the leader and takes it back, then restarts every host in turn.

    Args:
      hosts (list[host]): all the members of the cluster.
      s (struct): its settings; only scope counts.

    Returns:
      map[string, string]: "first", the leader before; "second", the one that took
        its place; and "after the restarts", the one at the end.

    Fails:
      Before anything changes, when the cluster is not whole. Later, when it does not
      recover in time: the host in question stays as it is then, and the next ones
      are not restarted.

    Example:
      log.info(str(drill(hosts, struct(scope = "pg"))))
    """
    whole = lambda: ready(s, hosts[0], len(hosts))
    first = whole()
    old = [h for h in hosts if h.name == first][0]
    others = [h for h in hosts if h.name != first]
    # From here to the start below the cluster has a member less.
    service.service(old, name = "patroni", state = "stopped", _become = True)
    second = retry(lambda: another(s, others[0], first), attempts = 60, delay = "2s")
    service.service(old, name = "patroni", state = "started", _become = True)
    retry(whole, attempts = 80, delay = "3s")
    # One at a time, and the next only when the cluster is whole.
    for h in hosts:
        system.reboot(h, _become = True)
        retry(whole, attempts = 80, delay = "3s")
    return {"first": first, "second": second, "after the restarts": whole()}

def another(s, h, first):
    """Gives the new leader, once there is one.

    Args:
      s (struct): the settings; only scope counts.
      h (host): a member that runs.
      first (string): the name of the old leader.

    Returns:
      string: the name of the new one.

    Fails:
      While the old one is still the leader, or there is none: use it with retry().

    Example:
      second = retry(lambda: another(s, others[0], first), attempts = 60, delay = "2s")
    """
    name = leader(s, h)
    if name == first:
        fail("patroni: %s still leads" % first)
    return name
