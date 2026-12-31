"""Makes a SPIRE trust domain on hosts of the fleet, of any kind.

  sidera course apply -f fleet.star -p trust_domain=example.org spire/install.star

One host has the SPIRE Server and the others an agent. An agent proves who it is
with a certificate of a CA that the course makes, in secrets/spire-TRUST_DOMAIN. A
second run changes nothing. On virtual machines of LXD use spire-lxd/install.star,
which needs no certificate.
"""

load("@op//local", "local")
load("//spire/discovery.star", "discovery")
load("//spire/spire.star", "check", "domain", "pick", "settings")
load("//spire/x509pop.star", "x509pop")

REQUIRES = requires(sidera = "[0.18.0,)")

PARAMS = params(
    server = param.string(default = "group:spire-server", doc = "the host of the SPIRE Server"),
    agents = param.string(default = "group:spire-agent", doc = "the hosts with a SPIRE Agent"),
    trust_domain = param.string(doc = "the name of the trust domain, such as example.org"),
    version = param.string(default = "1.16.1", doc = "the release of SPIRE"),
    entries = param.string(default = "", doc = "a YAML file of the project with the workloads; empty: none"),
    secrets = param.string(default = "secrets", doc = "the directory of the project for the CAs that the course makes"),
    issuer = param.string(default = "", doc = "where others get the keys to check tokens of SPIRE, such as https://spire.example.org:8443; empty: nowhere"),
    discovery = param.string(default = "", doc = "with issuer: the name of the host that serves them, one with an agent"),
    workers = param.string(default = "", doc = "the hosts, among those with an agent, on which sidera serve does runs, such as group:sidera: SPIRE then knows which voyage a run is; empty: none"),
)

def main(ctx):
    """Makes the trust domain, or brings it to the parameters.

    Returns:
      map[string, string]: by the name of the host, the SPIFFE ID of each agent.

    Fails:
      As domain() of spire.star and discovery() of discovery.star, and when only one of
      issuer and discovery is given.
    """
    p = ctx.params
    server, agents = pick(ctx.fleet, p.server, p.agents)
    entries = yaml.decode(local.read(src = p.entries).out.content) if p.entries else []
    s = settings(p.trust_domain, version = p.version, entries = entries, issuer = p.issuer, workers = [h.name for h in ctx.fleet.select(p.workers)] if p.workers else [])
    where = [h for h in agents if h.name == p.discovery]
    if bool(p.issuer) != bool(where) or bool(p.discovery) != bool(where):
        fail("spire: give issuer and discovery together, and as discovery the name of a host with an agent")
    check(server, agents, s.version)  # before the certificates
    node = x509pop(server, agents, p.trust_domain, secrets = p.secrets)
    ids = domain(server, agents, node, s)
    if where and ids:
        discovery(server, where[0], node, s, secrets = p.secrets)
    return ids
