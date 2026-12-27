r"""Proves that an OpenBao cluster survives a stop and the restart of each host.

  sidera course apply -f fleet.star -p hosts=group:bao \
      -p 'unseal_keys=["env:K1", "env:K2", "env:K3"]' openbao/drill.star

It stops the active member, waits for another one, and takes the first back; then
it restarts every host in turn, whose service must start by itself. A member that
restarts is sealed, and is unsealed again. Clients see the cluster fail over: for
a test cluster, or in a maintenance window.
"""

load("@op//service", "service")
load("@op//system", "system")
load("//openbao/cluster.star", "ready", "status", "unseal")

REQUIRES = requires(sidera = "[0.13.0,)")

PARAMS = params(
    hosts = param.string(doc = "the members of the cluster"),
    unseal_keys = param.list(of = "string", doc = "references of the key shares, such as env:K1: at least the threshold"),
)

def main(ctx):
    """Runs the drill on the hosts of the parameters.

    Returns:
      map[string, string]: the active members, as drill() gives them.

    Fails:
      As drill().
    """
    return drill([h for h in ctx.fleet.select(ctx.params.hosts)], [secret(k) for k in ctx.params.unseal_keys])

def drill(hosts, keys):
    """Stops the active member and takes it back, then restarts every host in turn.

    Args:
      hosts (list[host]): all the members of the cluster.
      keys (list[secret]): the key shares, at least as many as the threshold.

    Returns:
      map[string, string]: "first", the active member before; "second", the one that
        took its place; and "after the restarts", the one at the end.

    Fails:
      Before anything changes, when the cluster is not whole. Later, when it does not
      recover in time: the host in question stays as it is then, maybe sealed, and
      the next ones are not restarted.

    Example:
      drill(hosts, [secret("env:K1"), secret("env:K2"), secret("env:K3")])
    """
    first = ready(hosts)
    old = [h for h in hosts if h.name == first][0]
    others = [h for h in hosts if h.name != first]
    # From here to the start below the cluster has a member less.
    service.service(old, name = "openbao", state = "stopped", _become = True)
    second = retry(lambda: ready(others), attempts = 60, delay = "2s")
    service.service(old, name = "openbao", state = "started", _become = True)
    back(old, hosts, keys)
    # One at a time, and the next only when this one is unsealed.
    for h in hosts:
        system.reboot(h, _become = True)
        retry(lambda: status(h), attempts = 60, delay = "2s")
        back(h, hosts, keys)
    return {"first": first, "second": second, "after the restarts": ready(hosts)}

def back(h, hosts, keys):
    """Unseals a member that has restarted, and waits until the cluster is whole.

    Args:
      h (host): the member.
      hosts (list[host]): all the members.
      keys (list[secret]): the key shares.

    Fails:
      When the cluster is not whole within two minutes.

    Example:
      back(h, hosts, keys)
    """
    unseal([h], keys)
    retry(lambda: ready(hosts), attempts = 60, delay = "2s")
