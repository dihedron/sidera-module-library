"""Lets agents prove who they are with a certificate, on machines of any kind.

Each host makes a private key that never leaves it, and a CA of the project signs
a certificate for it. The attestor is x509pop, which is part of SPIRE.

  node = x509pop(server, agents, "example.org")
  domain(server, agents, node, settings("example.org"))
"""

load("@op//cmd", "cmd")
load("@op//file", "file")
load("//certs/certs.star", "authority", "certificate")
load("//platform/platform.star", "platforms")
load("//spire/spire.star", "ETC", "FAMILIES", "attestor", "prepared")

REQUIRES = requires(sidera = "[0.18.0,)")

TOOLS = tools(required = ["openssl"])

def x509pop(server, agents, trust_domain, secrets = "secrets"):
    """Gives each agent a certificate, and the server the CA that signed them.

    The CA is in SECRETS/spire-TRUST_DOMAIN: whoever has its key can pose as any
    agent. A certificate lasts a year, and a run renews it in its last four months.

    Args:
      server (host): the host of the server.
      agents (list[host]): the hosts of the agents.
      trust_domain (string): the name of the trust domain.
      secrets (string): the directory of the project for what the course makes.

    Returns:
      struct: the attestor, for domain(). The SPIFFE ID of an agent ends in
        /spire/agent/x509pop/HOST.

    Fails:
      When a host runs a system that is not supported.

    Example:
      node = x509pop(server, agents, "example.org")
    """
    ps = platforms([server] + [h for h in agents if h.name != server.name], FAMILIES, "spire")
    ca = authority(secrets, "spire-" + trust_domain)
    bundle, key, crt = ETC["spire-server"] + "/agents-ca.pem", ETC["spire-agent"] + "/agent.key", ETC["spire-agent"] + "/agent.crt"
    prepared(server, ps[server.name], "spire-server")
    file.content(server, path = bundle, data = ca.pem, mode = "0644", _become = True)

    def keys(h):
        prepared(h, ps[h.name], "spire-agent")
        file.content(h, path = crt, data = certificate(h, ca, key, "root", "root", "0600", [h.address]), mode = "0644", _become = True)

    join([spawn(keys, h) for h in agents])
    return attestor(
        "x509pop",
        # by name: the ID stays when the certificate is renewed
        server = {"ca_bundle_path": bundle, "agent_path_template": "/x509pop/{{ .Subject.CommonName }}"},
        agents = {h.name: {"private_key_path": key, "certificate_path": crt} for h in agents},
        ids = {h.name: "/spire/agent/x509pop/" + h.name for h in agents},
        selectors = ["x509pop:ca:fingerprint:" + _fingerprint(server, bundle)],
    )

def _fingerprint(h, path):
    """The SHA-1 of a certificate, by which x509pop names a CA; empty before it is there."""
    out = cmd.query(h, script = '[ ! -s "$1" ] || openssl x509 -in "$1" -noout -fingerprint -sha1', args = [path], _become = True).out.stdout
    return out.strip().partition("=")[2].replace(":", "").lower()
