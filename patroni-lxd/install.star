"""Makes a Patroni cluster from nothing but a YAML file of machines.

    sidera course apply -p nodes=nodes.yaml patroni-lxd/install.star

It makes the machines that are not there, as setup.star does, and on them etcd,
PostgreSQL and Patroni, with certificates and passwords of their own. The keys,
the CAs and the passwords are in secrets/, and the hosts in fleet.star, for the
courses that come later. A second run changes nothing.
"""

load("@op//local", "local")
load("//lxd-nodes/nodes.star", "connect", "read", "setup", "states")
load("//patroni/cluster.star", "cluster", "settings")

REQUIRES = requires(sidera = "[0.18.0,)")

PARAMS = params(
    nodes = param.string(default = "nodes.yaml", doc = "the YAML file that describes the machines; nodes.yaml of this module is an example"),
    group = param.string(default = "db", doc = "the group of the members in that file: 3 or 5 machines"),
    scope = param.string(default = "pg", doc = "the name of the cluster"),
    pg_major = param.string(default = "17", doc = "PostgreSQL's major version"),
    clients = param.list(of = "string", default = [], doc = "CIDRs that may connect, besides the members"),
)

def main(ctx):
    """Makes the machines and the cluster.

    Returns:
      string: the name of the leader, or "simulated" in a simulation of machines
      that are not there.

    Fails:
      As setup() of lxd-nodes, and as cluster() of patroni.
    """
    p = ctx.params
    reader = lambda f: local.read(src = f).out.content
    hosts = [h for h in setup(ctx.fleet, reader, nodes = p.nodes) if p.group in h.groups]
    # simulate: there is nothing to look at on a machine that is not there, or is off
    there = states(connect(read(reader(p.nodes))))
    if [h for h in hosts if there.get(h.name) != "Running"]:
        return "simulated"
    return cluster(hosts, settings(scope = p.scope, pg_major = p.pg_major, clients = p.clients))
