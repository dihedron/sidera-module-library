"""A drill on a running cluster of Patroni: stops the leader, waits for
another one, and takes the first back; then restarts every host in turn, whose
services must start by themselves. Clients see the cluster fail over: for a
test cluster, or in a maintenance window.

    sidera course apply -f fleet.star -p hosts=group:db patroni/drill.star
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
    return drill([h for h in ctx.fleet.select(ctx.params.hosts)], struct(scope = ctx.params.scope))

def drill(hosts, s):
    """The leaders, before and after each step; s holds the cluster's scope."""
    whole = lambda: ready(s, hosts[0], len(hosts))
    first = whole()
    old = [h for h in hosts if h.name == first][0]
    others = [h for h in hosts if h.name != first]
    service.service(old, name = "patroni", state = "stopped", _become = True)
    second = retry(lambda: another(s, others[0], first), attempts = 60, delay = "2s")
    service.service(old, name = "patroni", state = "started", _become = True)
    retry(whole, attempts = 80, delay = "3s")
    for h in hosts:
        system.reboot(h, _become = True)
        retry(whole, attempts = 80, delay = "3s")
    return {"first": first, "second": second, "after the restarts": whole()}

def another(s, h, first):
    """The leader's name, once it is not first."""
    name = leader(s, h)
    if name == first:
        fail("patroni: %s still leads" % first)
    return name
