"""A drill on a running etcd cluster: stops the leader, waits until the others
have another one and still agree, and takes the first back. Its clients go on
with the members that are left. A cluster of one is refused: it would only
stop.

    sidera course apply -f fleet.star -p hosts=group:etcd etcd/drill.star
"""

load("@op//service", "service")
load("//etcd/cluster.star", "healthy", "leader")

REQUIRES = requires(sidera = "[0.13.0,)")

PARAMS = params(hosts = param.string(doc = "the members of the cluster"))

def main(ctx):
    return drill([h for h in ctx.fleet.select(ctx.params.hosts)])

def drill(hosts):
    """The leaders, before and while the first is down."""
    if len(hosts) < 3:
        fail("etcd: a drill needs 3 or 5 members")
    healthy(hosts)
    first = leader(hosts)
    old = [h for h in hosts if h.name == first][0]
    others = [h for h in hosts if h.name != first]
    service.service(old, name = "etcd", state = "stopped", _become = True)
    second = retry(lambda: another(others, first), attempts = 30, delay = "1s")
    service.service(old, name = "etcd", state = "started", _become = True)
    retry(lambda: healthy(hosts), attempts = 60, delay = "2s")
    return {"first": first, "second": second}

def another(others, first):
    """The leader's name, once it is not first and the others answer."""
    name = leader(others)
    if name == first:
        fail("etcd: %s still leads" % first)
    healthy(others)
    return name
