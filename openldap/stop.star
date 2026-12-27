"""Takes a host out of the directory.

  sidera course apply -f fleet.star -p domain=example.org -p node=ldap2 openldap/stop.star

rejoin.star brings it back. It stops the service, not the machine.
"""

load("//openldap/ops.star", "stop")

REQUIRES = requires(sidera = "[0.18.0,)")

PARAMS = params(
    hosts = param.string(default = "group:ldap", doc = "all the hosts of the directory"),
    domain = param.string(doc = "the DNS domain of the directory"),
    node = param.string(doc = "the host to stop"),
)

def main(ctx):
    """Stops the host.

    Returns:
      dict: how each host is now.

    Fails:
      When no other host serves with all the changes; nothing is changed then.
    """
    p = ctx.params
    return stop([h for h in ctx.fleet.select(p.hosts)], p.domain, p.node)
