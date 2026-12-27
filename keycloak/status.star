"""Says how each host of Keycloak is.

  sidera course apply -f fleet.star keycloak/status.star

It changes nothing, and needs no password.
"""

load("//keycloak/ops.star", "status")

REQUIRES = requires(sidera = "[0.18.0,)")

PARAMS = params(
    hosts = param.string(default = "group:kc", doc = "the host, or all the members of the cluster"),
)

def main(ctx):
    """Asks each host.

    Returns:
      dict: how each one is, as status() of ops.star gives it.
    """
    return status([h for h in ctx.fleet.select(ctx.params.hosts)])
