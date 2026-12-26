"""An etcd cluster on the fleet's hosts (etcd/cluster.star).

    sidera course apply -f fleet.star -p hosts=group:etcd -p tls=pki etcd/main.star

tls is a directory of the project with ca.crt, and NAME.crt and NAME.key for
each host.
"""

load("@op//local", "local")
load("//etcd/cluster.star", "cluster", "settings")

REQUIRES = requires(sidera = "[0.13.0,)")

PARAMS = params(
    hosts = param.string(default = "group:etcd", doc = "the members: 1, 3 or 5 hosts"),
    tls = param.string(doc = "directory of the project with ca.crt, NAME.crt and NAME.key"),
    version = param.string(default = "3.6.5", doc = "etcd's release"),
    name = param.string(default = "etcd", doc = "the name of the cluster"),
)

def main(ctx):
    p = ctx.params
    hosts = [h for h in ctx.fleet.select(p.hosts)]
    read = lambda f: local.read(src = p.tls + "/" + f).out.content
    return cluster(hosts, settings(
        ca = read("ca.crt"),
        certs = {h.name: read(h.name + ".crt") for h in hosts},
        keys = {h.name: secret("file:%s/%s.key" % (p.tls, h.name)) for h in hosts},
        version = p.version, name = p.name,
    ))
