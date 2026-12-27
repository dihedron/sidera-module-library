"""Moves Kafka to a newer release, one member at a time.

  sidera course apply -f fleet.star -p version=4.4.0 kafka/upgrade.star
  sidera course apply -f fleet.star -p version=4.4.0 -p finalize=true kafka/upgrade.star

The second lets the cluster use what the release brought, and has no way back:
run it when the release has proved itself. It takes no backup.
"""

load("//kafka/ops.star", "upgrade")

REQUIRES = requires(sidera = "[0.18.0,)")

PARAMS = params(
    hosts = param.string(default = "group:kafka", doc = "all the members of the cluster, in the order of install.star"),
    version = param.string(doc = "the release to have"),
    sha256 = param.string(default = "", doc = "SHA-256 of kafka_2.13-VERSION.tgz; empty for a release that the module knows"),
    mirror = param.string(default = "https://downloads.apache.org/kafka", doc = "where VERSION/kafka_2.13-VERSION.tgz is"),
    finalize = param.bool(default = False, doc = "let the cluster use what the release brought, for good"),
)

def main(ctx):
    """Upgrades the members, the active controller last.

    Returns:
      map[string, string]: by the name of the member, the release it has.

    Fails:
      When the cluster is not whole, or for an older release; nothing is changed then.
      When a member does not come back; the next ones stay as they are.
    """
    p = ctx.params
    return upgrade([h for h in ctx.fleet.select(p.hosts)], p.version, sha256 = p.sha256, mirror = p.mirror, finalize = p.finalize)
