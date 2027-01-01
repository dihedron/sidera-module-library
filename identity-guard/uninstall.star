"""Removes identity-guard from hosts; the configuration and the programs stay unless told otherwise.

  sidera course apply -f fleet.star identity-guard/uninstall.star

What it protected is open to everyone then.
"""

load("//identity-guard/guard.star", "uninstall")

REQUIRES = requires(sidera = "[0.18.0,)")

PARAMS = params(
    hosts = param.string(default = "group:identity-guard", doc = "the hosts"),
    data = param.bool(default = False, doc = "delete the configuration and the programs in /opt/metadata-clients too, for good"),
)

def main(ctx):
    """Removes the software from all hosts at once.

    Returns:
      map[string, bool]: by the name of the host, whether something changed.
    """
    hosts = ctx.fleet.select(ctx.params.hosts)
    res = parallel(hosts, lambda h: uninstall(h, data = ctx.params.data))
    return {h.name: res[h].value for h in hosts}
