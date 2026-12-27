"""Proves that an etcd cluster goes on without its leader.

  sidera course apply -f fleet.star -p hosts=group:etcd etcd/drill.star

It stops the leader, waits until the others have another one and still agree,
and takes the first back. Clients go on with the members that are left. A
cluster of one is refused: it would only stop.
"""

load("@op//service", "service")
load("//etcd/cluster.star", "healthy", "leader")

REQUIRES = requires(sidera = "[0.13.0,)")

PARAMS = params(hosts = param.string(doc = "the members of the cluster"))

def main(ctx):
    """Runs the drill on the hosts of the parameter.

    Returns:
      map[string, string]: "first", the leader before, and "second", the one that
        took its place.

    Fails:
      As drill().
    """
    return drill([h for h in ctx.fleet.select(ctx.params.hosts)])

def drill(hosts):
    """Stops the leader, waits for another, and takes the first back.

    Args:
      hosts (list[host]): all the members of the cluster.

    Returns:
      map[string, string]: "first", the leader before, and "second", the one that
        took its place.

    Fails:
      Before anything changes: with less than 3 members, or when one does not answer.
      When the others have no leader after 30 attempts; the first is still stopped
      then, and etcd/install.star starts it again.

    Example:
      log.info(str(drill(hosts)))
    """
    if len(hosts) < 3:
        fail("etcd: a drill needs 3 or 5 members")
    healthy(hosts)
    first = leader(hosts)
    old = [h for h in hosts if h.name == first][0]
    others = [h for h in hosts if h.name != first]
    # From here to the start below the cluster has a member less.
    service.service(old, name = "etcd", state = "stopped", _become = True)
    second = retry(lambda: another(others, first), attempts = 30, delay = "1s")
    service.service(old, name = "etcd", state = "started", _become = True)
    retry(lambda: healthy(hosts), attempts = 60, delay = "2s")
    return {"first": first, "second": second}

def another(others, first):
    """Gives the new leader, once there is one and the others answer.

    Args:
      others (list[host]): the members that run.
      first (string): the name of the old leader.

    Returns:
      string: the name of the new one.

    Fails:
      While the old one is still the leader, or there is none: use it with retry().

    Example:
      second = retry(lambda: another(others, first), attempts = 30, delay = "1s")
    """
    name = leader(others)
    if name == first:
        fail("etcd: %s still leads" % first)
    healthy(others)
    return name
