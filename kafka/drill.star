"""A drill on a running cluster of Kafka: stops the active controller, waits
for another one, and takes the first back; then restarts every host in turn,
whose service must start by itself. Clients see brokers come and go: for a test
cluster, or in a maintenance window.

    sidera course apply -f fleet.star -p hosts=group:kafka kafka/drill.star
"""

load("@op//service", "service")
load("@op//system", "system")
load("//kafka/cluster.star", "ready", "status")

REQUIRES = requires(sidera = "[0.13.0,)")

PARAMS = params(
    hosts = param.string(doc = "the members of the cluster, in the order of its course"),
)

def main(ctx):
    return drill([h for h in ctx.fleet.select(ctx.params.hosts)])

def drill(hosts):
    """The active controllers, before and after each step."""
    whole = lambda: ready(hosts)
    first = retry(whole, attempts = 20, delay = "3s")
    old = [h for h in hosts if h.name == first][0]
    other = [h for h in hosts if h.name != first][0]
    service.service(old, name = "kafka", state = "stopped", _become = True)
    second = retry(lambda: another(hosts, other, first), attempts = 60, delay = "2s")
    service.service(old, name = "kafka", state = "started", _become = True)
    retry(whole, attempts = 60, delay = "3s")
    for h in hosts:
        system.reboot(h, _become = True)
        retry(whole, attempts = 60, delay = "3s")
    return {"first": first, "second": second, "after the restarts": whole()}

def another(hosts, h, first):
    """The active controller as h sees it, once it is not first."""
    name = hosts[status(h).leader - 1].name
    if name == first:
        fail("kafka: %s is still the active controller" % first)
    return name
