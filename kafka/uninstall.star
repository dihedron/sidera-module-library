"""Removes Kafka; the records stay unless told otherwise.

  sidera course apply -f fleet.star kafka/uninstall.star

kafka/install.star makes the same cluster again of the records that stay.
"""

load("//kafka/ops.star", "uninstall")

REQUIRES = requires(sidera = "[0.18.0,)")

PARAMS = params(
    hosts = param.string(default = "group:kafka", doc = "all the members of the cluster, in the order of install.star"),
    name = param.string(default = "kafka", doc = "the name of the cluster"),
    data = param.bool(default = False, doc = "delete the records, the settings, the certificates and the keys on the hosts too, for good"),
    confirm = param.string(default = "", doc = "with data: the name of the cluster"),
)

def main(ctx):
    """Removes the software, which takes up to two minutes.

    Fails:
      When data is asked for without the name of the cluster in confirm; nothing is
      changed then.
    """
    p = ctx.params
    uninstall([h for h in ctx.fleet.select(p.hosts)], name = p.name, data = p.data, confirm = p.confirm)
