"""Says how each host of the directory is.

  sidera course apply -f fleet.star -p domain=example.org openldap/status.star

It changes nothing, and needs no password.
"""

load("//openldap/ops.star", "status")

REQUIRES = requires(sidera = "[0.18.0,)")

PARAMS = params(
    hosts = param.string(default = "group:ldap", doc = "all the hosts of the directory"),
    domain = param.string(doc = "the DNS domain of the directory"),
)

def main(ctx):
    """Asks each host.

    Returns:
      dict: how each one is, as status() of ops.star gives it.
    """
    return status([h for h in ctx.fleet.select(ctx.params.hosts)], ctx.params.domain)
