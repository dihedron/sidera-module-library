r"""Makes a Kafka cluster on the hosts of the fleet.

  sidera course apply -f fleet.star -p hosts=group:kafka -p tls=pki \
      -p cluster_id=ID -p version=4.4.0 -p sha256=HASH kafka/install.star

tls is a directory of the project with ca.crt, and NAME.crt and NAME.key for
each host. A second run changes nothing; a run with another version or with new
certificates restarts one member after another. cluster.star does the work.
"""

load("@op//local", "local")
load("//kafka/cluster.star", "cluster", "settings")

REQUIRES = requires(sidera = "[0.13.0,)")

PARAMS = params(
    hosts = param.string(default = "group:kafka", doc = "the members: 3 or 5 hosts, always in the same order"),
    tls = param.string(doc = "directory of the project with ca.crt, NAME.crt and NAME.key"),
    cluster_id = param.string(doc = "the cluster's id, 16 random bytes in URL-safe base64, made once"),
    version = param.string(doc = "Kafka's release"),
    sha256 = param.string(doc = "SHA-256 of kafka_2.13-VERSION.tgz"),
    mirror = param.string(default = "https://downloads.apache.org/kafka", doc = "where VERSION/kafka_2.13-VERSION.tgz is"),
    heap = param.string(default = "1g", doc = "the most memory of Java's heap"),
)

def main(ctx):
    """Makes the cluster, or brings it to the parameters.

    Returns:
      string: the name of the active controller, once the cluster is whole.

    Fails:
      As cluster() of cluster.star.
    """
    p = ctx.params
    hosts = [h for h in ctx.fleet.select(p.hosts)]
    read = lambda f: local.read(src = p.tls + "/" + f).out.content
    # The key goes as a reference: only the operation that writes it reads the file.
    return cluster(hosts, settings(
        ca = read("ca.crt"),
        certs = {h.name: read(h.name + ".crt") for h in hosts},
        keys = {h.name: secret("file:%s/%s.key" % (p.tls, h.name)) for h in hosts},
        cluster_id = p.cluster_id, version = p.version, sha256 = p.sha256, mirror = p.mirror, heap = p.heap,
    ))
