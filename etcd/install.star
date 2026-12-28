"""Makes an etcd cluster on the hosts of the fleet.

  sidera course apply -f fleet.star -p hosts=group:etcd etcd/install.star

It makes the certificates: the CA is in secrets/etcd-NAME, and each host keeps a
key of its own. With -p tls=pki it takes yours: pki is a directory of the project
with ca.crt, and NAME.crt and NAME.key for each host. A second run changes nothing; a run with another version or with new
certificates restarts one member after another. cluster.star does the work.
"""

load("@op//local", "local")
load("//etcd/cluster.star", "cluster", "settings")

REQUIRES = requires(sidera = "[0.18.0,)")

PARAMS = params(
    hosts = param.string(default = "group:etcd", doc = "the members: 1, 3 or 5 hosts"),
    tls = param.string(default = "", doc = "directory of the project with ca.crt, NAME.crt and NAME.key; empty: the course makes them"),
    secrets = param.string(default = "secrets", doc = "the directory of the project for what the course makes"),
    version = param.string(default = "3.6.18", doc = "etcd's release"),
    name = param.string(default = "etcd", doc = "the name of the cluster"),
)

def main(ctx):
    """Makes the cluster, or brings it to the parameters.

    Returns:
      list[string]: where clients reach the members, "ADDRESS:2379" for each.

    Fails:
      As cluster() of cluster.star.
    """
    p = ctx.params
    hosts = [h for h in ctx.fleet.select(p.hosts)]
    if not p.tls:
        return cluster(hosts, settings(version = p.version, name = p.name, secrets = p.secrets))
    read = lambda f: local.read(src = p.tls + "/" + f).out.content
    # The key goes as a reference: only the operation that writes it reads the file.
    return cluster(hosts, settings(
        ca = read("ca.crt"),
        certs = {h.name: read(h.name + ".crt") for h in hosts},
        keys = {h.name: secret("file:%s/%s.key" % (p.tls, h.name)) for h in hosts},
        version = p.version, name = p.name,
    ))
