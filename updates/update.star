"""Brings hosts up to date, some at a time, and restarts those that need it.

  sidera course simulate -f fleet.star -p hosts=group:web updates/update.star
  sidera course apply -f fleet.star -p hosts=group:web -p port=443 updates/update.star

It stops at the first hosts that fail or do not answer afterwards, so that a bad update
does not reach the others.
"""

load("//updates/updates.star", "apply", "restart")

REQUIRES = requires(sidera = "[0.18.0,)")

PARAMS = params(
    hosts = param.string(doc = "the hosts, such as group:web"),
    batch = param.int(default = 1, doc = "how many hosts at a time"),
    security = param.bool(default = False, doc = "only updates for security; not on Alpine"),
    exclude = param.list(default = [], doc = "packages that stay as they are"),
    restarts = param.bool(default = True, doc = "restart a host, or its services, if there is a reason"),
    port = param.int(default = 0, doc = "a TCP port on the host that must answer before the next hosts; 0 for none"),
)

def main(ctx):
    """Updates the hosts, batch by batch.

    Returns:
      dict: for each host its updates, as "NAME OLD NEW", and what restarted.

    Fails:
      When a host fails, or its port does not answer within five minutes. The hosts of
      the next batches are not touched then.
    """
    p = ctx.params

    def one(h):
        done = apply(h, security = p.security, exclude = p.exclude)
        again = restart(h) if p.restarts else ""
        if p.port:
            wait_for(h, condition = "port", port = p.port, timeout = "5m")
        return {"updates": ["%s %s %s" % (u.name, u.old, u.new) for u in done], "restarted": again}

    hosts = ctx.fleet.select(p.hosts)
    res = serial(hosts, one, batch = p.batch)
    return {h.name: res[h].value for h in hosts}
