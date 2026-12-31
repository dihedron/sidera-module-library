"""Makes a SPIRE trust domain on virtual machines of LXD, and the machines too.

  sidera course apply -p nodes=nodes.yaml -p url=https://10.0.0.5:8443 -p trust_domain=example.org spire-lxd/install.star

The machine in the group spire-server gets the SPIRE Server, and every other one an
agent, which proves through LXD which machine it runs in. For machines that are
there already give hosts and project instead of nodes. A second run changes
nothing. lxd.star and the modules spire and lxd-nodes do the work.
"""

load("@op//local", "local")
load("//lxd-nodes/nodes.star", "connect", "read", "remote", "setup", "states")
load("//spire-lxd/lxd.star", "lxd_iid", "reach")
load("//spire/discovery.star", "discovery")
load("//spire/spire.star", "domain", "settings")

REQUIRES = requires(sidera = "[0.18.0,)")

PARAMS = params(
    nodes = param.string(default = "nodes.yaml", doc = "the YAML file that describes the machines; nodes.yaml of this module is an example"),
    hosts = param.string(default = "", doc = "instead of nodes: machines of the fleet that LXD has already, such as group:spire"),
    project = param.string(default = "", doc = "with hosts: their LXD project"),
    server = param.string(default = "spire-server", doc = "the group of the one machine with the SPIRE Server; the others get an agent"),
    url = param.string(default = "", doc = "the address of LXD's API, such as https://10.0.0.5:8443; empty: the LXD of this machine"),
    tls = param.string(default = "secrets/lxd", doc = "with url: the directory with client.crt, client.key and server.crt"),
    api = param.string(default = "", doc = "the address of LXD's API as the SPIRE Server reaches it; empty: url"),
    trust_domain = param.string(doc = "the name of the trust domain, such as example.org"),
    version = param.string(default = "1.16.1", doc = "the release of SPIRE"),
    plugin_version = param.string(default = "0.4.3", doc = "the release of lxd-spiffe"),
    server_id = param.string(default = "lxd", doc = "a name for this LXD, part of the SPIFFE ID of every agent"),
    entries = param.string(default = "", doc = "a YAML file of the project with the workloads; empty: none"),
    issuer = param.string(default = "", doc = "where others get the keys to check tokens of SPIRE, such as https://spire.example.org:8443; empty: nowhere"),
    discovery = param.string(default = "", doc = "with issuer: the name of the machine that serves them, one with an agent"),
    workers = param.string(default = "", doc = "the group of the machines on which sidera serve does runs: SPIRE then knows which voyage a run is; empty: none"),
    identity = param.bool(default = True, doc = "make the identity of the SPIRE Server in LXD; false: somebody else does, and the course says how"),
)

def main(ctx):
    """Makes the machines and the trust domain.

    Returns:
      map[string, string]: by the name of the machine, the SPIFFE ID of its agent;
        empty in a simulation of machines that are not there.

    Fails:
      As setup() of lxd-nodes, lxd_iid() of lxd.star and domain() of spire. When not
      exactly one machine is in the group of the server.
    """
    p = ctx.params
    reader = lambda f: local.read(src = f).out.content
    # What can be wrong in the parameters comes first: machines take minutes.
    entries = yaml.decode(reader(p.entries)) if p.entries else []
    if bool(p.issuer) != bool(p.discovery):
        fail("spire-lxd: give issuer and discovery together")
    api = p.api or p.url
    if not api:
        fail("spire-lxd: give url or api: the SPIRE Server reaches LXD over the network only")
    args = remote(p.url, p.tls)
    if p.hosts:
        if not p.project:
            fail("spire-lxd: with hosts, give their LXD project too")
        project, groups = p.project, [(h.name, h.groups) for h in ctx.fleet.select(p.hosts)]
    else:
        spec = read(reader(p.nodes))
        project, groups = spec.project, [(n["name"], n["groups"]) for n in spec.nodes]
    if len([1 for _, g in groups if p.server in g]) != 1 or len(groups) < 2:
        fail("spire-lxd: want one machine in the group %s, and at least one that is not" % p.server)
    if p.discovery and p.discovery not in [name for name, g in groups if p.server not in g]:
        fail("spire-lxd: discovery: want the name of a machine with an agent")
    workers = [name for name, g in groups if p.workers and p.workers in g]
    if p.workers and (not workers or [1 for _, g in groups if p.workers in g and p.server in g]):
        fail("spire-lxd: workers: want a group of machines with an agent, and %s is not" % p.workers)
    s = settings(p.trust_domain, version = p.version, entries = entries, issuer = p.issuer, workers = workers)
    if p.hosts:
        hosts = [h for h in ctx.fleet.select(p.hosts)]
    else:
        hosts = [h for h in setup(ctx.fleet, reader, nodes = p.nodes, lxd_args = args)]
        # simulate: there is nothing to look at on a machine that is not there, or is off
        there = states(connect(spec, **args))
        if [h for h in hosts if there.get(h.name) != "Running"]:
            return {}
    server = [h for h in hosts if p.server in h.groups][0]
    agents = [h for h in hosts if h.name != server.name]
    node = lxd_iid(
        reach(project, args), server, agents, p.trust_domain, api = api, version = p.version,
        plugin_version = p.plugin_version, server_id = p.server_id, own_identity = p.identity,
    )
    ids = domain(server, agents, node, s)
    if p.discovery and ids:
        discovery(server, [h for h in agents if h.name == p.discovery][0], node, s)
    return ids
