"""A drill on a running cluster of OpenBao: stops the active member, waits for
another one, and takes the first back; then restarts every host in turn, whose
service must start by itself. Each member is unsealed again. Clients see the
cluster fail over: for a test cluster, or in a maintenance window.

    sidera course apply -f fleet.star -p hosts=group:bao \\
        -p 'unseal_keys=["env:K1", "env:K2", "env:K3"]' openbao/drill.star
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
    return drill([h for h in ctx.fleet.select(ctx.params.hosts)], [secret(k) for k in ctx.params.unseal_keys])

def drill(hosts, keys):
    """The active members, before and after each step."""
    first = ready(hosts)
    old = [h for h in hosts if h.name == first][0]
    others = [h for h in hosts if h.name != first]
    service.service(old, name = "openbao", state = "stopped", _become = True)
    second = retry(lambda: ready(others), attempts = 60, delay = "2s")
    service.service(old, name = "openbao", state = "started", _become = True)
    back(old, hosts, keys)
    for h in hosts:
        system.reboot(h, _become = True)
        retry(lambda: status(h), attempts = 60, delay = "2s")
        back(h, hosts, keys)
    return {"first": first, "second": second, "after the restarts": ready(hosts)}

def back(h, hosts, keys):
    """h unsealed, and the whole cluster ready."""
    unseal([h], keys)
    retry(lambda: ready(hosts), attempts = 60, delay = "2s")
