"""Makes a SPIRE trust domain on hosts of the fleet, of any kind.

  sidera course apply -f fleet.star -p trust_domain=example.org spire/install.star

One host has the SPIRE Server and the others an agent. An agent proves who it is
with a certificate of a CA that the course makes, in secrets/spire-TRUST_DOMAIN. A
second run changes nothing. On virtual machines of LXD use spire-lxd/install.star,
which needs no certificate.
"""

load("@op//local", "local")
load("//spire/spire.star", "check", "domain", "pick", "settings")
load("//spire/x509pop.star", "x509pop")

REQUIRES = requires(sidera = "[0.18.0,)")

PARAMS = params(
    server = param.string(default = "group:spire-server", doc = "the host of the SPIRE Server"),
    agents = param.string(default = "group:spire-agent", doc = "the hosts with a SPIRE Agent"),
    trust_domain = param.string(doc = "the name of the trust domain, such as example.org"),
    version = param.string(default = "1.16.1", doc = "the release of SPIRE"),
    entries = param.string(default = "", doc = "a YAML file of the project with the workloads; empty: none"),
    secrets = param.string(default = "secrets", doc = "the directory of the project for the CA that the course makes"),
)

def main(ctx):
    """Makes the trust domain, or brings it to the parameters.

    Returns:
      map[string, string]: by the name of the host, the SPIFFE ID of each agent.

    Fails:
      As domain() of spire.star.
    """
    p = ctx.params
    server, agents = pick(ctx.fleet, p.server, p.agents)
    entries = yaml.decode(local.read(src = p.entries).out.content) if p.entries else []
    s = settings(p.trust_domain, version = p.version, entries = entries)
    check(server, agents, s.version)  # before the certificates
    return domain(server, agents, x509pop(server, agents, p.trust_domain, secrets = p.secrets), s)
