"""Installs the newest OpenLDAP of the distributions, one host after another.

  sidera course apply -f fleet.star -p domain=example.org openldap/upgrade.star

It takes no backup: slapcat makes one.
"""

load("//openldap/ops.star", "upgrade")

REQUIRES = requires(sidera = "[0.18.0,)")

PARAMS = params(
    hosts = param.string(default = "group:ldap", doc = "all the hosts of the directory"),
    domain = param.string(doc = "the DNS domain of the directory"),
)

def main(ctx):
    """Upgrades the hosts.

    Returns:
      map[string, string]: by the name of the host, the version of slapd.

    Fails:
      When a host does not serve, or lacks changes; nothing is changed then. When one
      does not come back; the next ones stay as they are.
    """
    return upgrade([h for h in ctx.fleet.select(ctx.params.hosts)], ctx.params.domain)
