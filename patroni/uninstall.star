"""Removes PostgreSQL, Patroni and etcd; the data stay unless told otherwise.

  sidera course apply -f fleet.star patroni/uninstall.star

patroni/install.star makes the same cluster again of the data that stay.
"""

load("//patroni/ops.star", "uninstall")

REQUIRES = requires(sidera = "[0.13.0,)")

PARAMS = params(
    hosts = param.string(default = "group:db", doc = "all the members of the cluster"),
    scope = param.string(default = "pg", doc = "the name of the cluster"),
    pg_major = param.string(default = "17", doc = "the major version of PostgreSQL"),
    etcd_hosts = param.string(default = "", doc = "where etcd is, if not on the members"),
    keep_etcd = param.bool(default = False, doc = "leave etcd where it is"),
    data = param.bool(default = False, doc = "delete the database, the certificates and the passwords too, for good"),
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
    etcd = [] if p.keep_etcd else [h for h in ctx.fleet.select(p.etcd_hosts or p.hosts)]
    uninstall(hosts, struct(scope = p.scope, pg_major = p.pg_major), etcd_hosts = etcd, data = p.data, confirm = p.confirm)
