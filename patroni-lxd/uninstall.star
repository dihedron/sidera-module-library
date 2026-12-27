"""Removes PostgreSQL, Patroni and etcd from the machines, which stay.

    sidera course apply -f fleet.star patroni-lxd/uninstall.star

The database, the certificates and the passwords stay, and install.star makes the
same cluster of them again. teardown.star deletes the machines too.
"""

load("//patroni/ops.star", "uninstall")

REQUIRES = requires(sidera = "[0.18.0,)")

PARAMS = params(
    hosts = param.string(default = "group:db", doc = "the members of the cluster"),
    scope = param.string(default = "pg", doc = "the name of the cluster"),
    pg_major = param.string(default = "17", doc = "the major version of PostgreSQL"),
    data = param.bool(default = False, doc = "delete the database, the certificates and the passwords on the machines too, for good"),
    confirm = param.string(default = "", doc = "with data: the name of the cluster"),
)

def main(ctx):
    """Removes the software.

    Fails:
      When data is asked for without the name of the cluster in confirm; nothing is
      changed then.
    """
    p = ctx.params
    hosts = [h for h in ctx.fleet.select(p.hosts)]
    uninstall(hosts, struct(scope = p.scope, pg_major = p.pg_major), etcd_hosts = hosts, data = p.data, confirm = p.confirm)
