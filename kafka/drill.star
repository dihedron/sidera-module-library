"""Proves that a Kafka cluster survives a stop and the restart of each host.

  sidera course apply -f fleet.star -p hosts=group:kafka kafka/drill.star

It stops the active controller, waits for another one, and takes the first back;
then it restarts every host in turn, whose service must start by itself. Clients
see brokers come and go: for a test cluster, or in a maintenance window.
"""

load("@op//service", "service")
load("@op//system", "system")
load("//kafka/cluster.star", "ready", "status")

REQUIRES = requires(sidera = "[0.13.0,)")

PARAMS = params(
    hosts = param.string(doc = "the members of the cluster, in the order of its course"),
)

def main(ctx):
    """Runs the drill on the hosts of the parameter.

    Returns:
      map[string, string]: the active controllers, as drill() gives them.

    Fails:
      As drill().
    """
    return drill([h for h in ctx.fleet.select(ctx.params.hosts)])

def drill(hosts):
    """Stops the active controller and takes it back, then restarts every host in turn.

    Args:
      hosts (list[host]): all the members, in the order that cluster() had.

    Returns:
      map[string, string]: "first", the active controller before; "second", the one
        that took its place; and "after the restarts", the one at the end.

    Fails:
      Before anything changes, when the cluster is not whole within a minute. Later,
      when it does not recover in time: the host in question stays as it is then, and
      the next ones are not restarted.

    Example:
      log.info(str(drill(hosts)))
    """
    whole = lambda: ready(hosts)
    first = retry(whole, attempts = 20, delay = "3s")
    old = [h for h in hosts if h.name == first][0]
    other = [h for h in hosts if h.name != first][0]
    # From here to the start below the cluster has a member less.
    service.service(old, name = "kafka", state = "stopped", _become = True)
    second = retry(lambda: another(hosts, other, first), attempts = 60, delay = "2s")
    service.service(old, name = "kafka", state = "started", _become = True)
    retry(whole, attempts = 60, delay = "3s")
    # One at a time, and the next only when the cluster is whole.
    for h in hosts:
        system.reboot(h, _become = True)
        retry(whole, attempts = 60, delay = "3s")
    return {"first": first, "second": second, "after the restarts": whole()}

def another(hosts, h, first):
    """Gives the new active controller, once there is one.

    Args:
      hosts (list[host]): all the members, in the order that cluster() had.
      h (host): a member that runs.
      first (string): the name of the old one.

    Returns:
      string: the name of the new one.

    Fails:
      While the old one is still the active controller, or there is none: use it with
      retry().

    Example:
      second = retry(lambda: another(hosts, hosts[1], first), attempts = 60, delay = "2s")
    """
    name = hosts[status(h).leader - 1].name
    if name == first:
        fail("kafka: %s is still the active controller" % first)
    return name
