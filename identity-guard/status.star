"""Says what identity-guard has in force on each host.

  sidera course apply -f fleet.star identity-guard/status.star

It changes nothing.
"""

load("//identity-guard/guard.star", "status")

REQUIRES = requires(sidera = "[0.18.0,)")

PARAMS = params(
    hosts = param.string(default = "group:identity-guard", doc = "the hosts"),
)

def main(ctx):
    """Asks the hosts, all at once.

    Returns:
      dict: for each host its version, whether the service is running, and the policies
        that are in force.
    """
    hosts = ctx.fleet.select(ctx.params.hosts)
    res = parallel(hosts, status)
    return {h.name: {"version": res[h].value.version, "running": res[h].value.running, "policies": res[h].value.policies} for h in hosts}
