"""Brings a host back that stop.star took out.

  sidera course apply -f fleet.star -p domain=example.org -p node=ldap2 openldap/rejoin.star
"""

load("//openldap/ops.star", "rejoin")

REQUIRES = requires(sidera = "[0.18.0,)")

PARAMS = params(
    hosts = param.string(default = "group:ldap", doc = "all the hosts of the directory"),
    domain = param.string(doc = "the DNS domain of the directory"),
    node = param.string(doc = "the host to bring back"),
)

def main(ctx):
    """Starts the host, and waits until it holds what it missed.

    Returns:
      dict: how each host is now.

    Fails:
      When the host does not answer, or does not catch up.
    """
    p = ctx.params
    return rejoin([h for h in ctx.fleet.select(p.hosts)], p.domain, p.node)
