"""Brings a member back that stop.star took out.

  sidera course apply -f fleet.star -p node=bao2 \\
      -p 'unseal_keys=["env:K1", "env:K2", "env:K3"]' openbao/rejoin.star

Without unseal_keys it waits for half an hour until people have unsealed it.
"""

load("//openbao/ops.star", "rejoin")

REQUIRES = requires(sidera = "[0.18.0,)")

PARAMS = params(
    hosts = param.string(default = "group:bao", doc = "all the members of the cluster"),
    node = param.string(doc = "the member to bring back"),
    unseal_keys = param.list(of = "string", default = [], doc = "references of the key shares, such as env:K1: at least the threshold; empty: people unseal"),
)

def main(ctx):
    """Starts the member, and has it unsealed.

    Returns:
      dict: the active member and how each one is.

    Fails:
      When the member does not answer, or stays sealed.
    """
    p = ctx.params
    return rejoin([h for h in ctx.fleet.select(p.hosts)], p.node, [secret(k) for k in p.unseal_keys])
