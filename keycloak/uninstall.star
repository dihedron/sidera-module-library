"""Removes Keycloak; its embedded database stays unless told otherwise.

  sidera course apply -f fleet.star keycloak/uninstall.star

keycloak/install.star makes the same one again of what stays. A PostgreSQL
database is never touched.
"""

load("//keycloak/ops.star", "uninstall")

REQUIRES = requires(sidera = "[0.18.0,)")

PARAMS = params(
    hosts = param.string(default = "group:kc", doc = "the host, or all the members of the cluster"),
    name = param.string(default = "keycloak", doc = "the name of the installation"),
    data = param.bool(default = False, doc = "delete the embedded database, the settings, the certificates and the keys on the hosts too, for good"),
    confirm = param.string(default = "", doc = "with data: the name of the installation"),
)

def main(ctx):
    """Removes the software from every host.

    Fails:
      When data is asked for without the name in confirm; nothing is changed then.
    """
    p = ctx.params
    uninstall([h for h in ctx.fleet.select(p.hosts)], name = p.name, data = p.data, confirm = p.confirm)
