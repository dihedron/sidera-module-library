"""Lets others check the tokens of a trust domain: SPIRE's OIDC discovery provider.

A workload can ask SPIRE for a signed token (a JWT-SVID) and sign in with it, to
OpenBao for example. Whoever gets the token needs the public keys of SPIRE, which
change by themselves: the provider serves them over HTTPS.

  s = settings("example.org", issuer = "https://spire.example.org:8443")
  if domain(server, agents, node, s):
      discovery(server, agents[0], node, s)
"""

load("@op//cmd", "cmd")
load("@op//file", "file")
load("@op//user", "user")
load("//certs/certs.star", "authority", "certificate")
load("//platform/platform.star", "daemon", "platforms", "running")
load("//spire/spire.star", "ETC", "FAMILIES", "PROVIDER", "SOCKETS", "address_of", "entries_of", "registered", "software")

REQUIRES = requires(sidera = "[0.18.0,)")

TOOLS = tools(required = ["grep", "openssl"])

# The account of the provider, by which SPIRE knows it. It has no right but to read the
# public keys.
ACCOUNT = "spire-oidc"
# The path of its SPIFFE ID.
IDENTITY = "/spire-oidc"

def discovery(server, h, node, s, secrets = "secrets"):
    """Serves the public keys of a trust domain at the address that its tokens name.

    The provider runs on the host of an agent and gets the keys from it. It does not
    belong on the host of the server: there it would use the socket that can issue
    any identity. A CA of the project signs its certificate, for the name in the
    issuer; others trust SECRETS/spire-oidc-TRUST_DOMAIN/ca.crt. A run renews the
    certificate in its last four months. The host has to be reached by that name.

    Args:
      server (host): the host of the SPIRE Server.
      h (host): the host for the provider, which has an agent.
      node (struct): how the agents prove who they are, as domain() got it.
      s (struct): what settings() returned, with an issuer.
      secrets (string): the directory of the project for what the course makes.

    Returns:
      string: the certificate of the CA, as PEM.

    Fails:
      Before anything changes: without an issuer, and when h has no agent of the
      domain. Later: when the provider does not serve the keys within two minutes.

    Example:
      ca = discovery(server, agents[0], node, s)
    """
    if not s.issuer:
        fail("spire: the provider needs settings(issuer = ...): the address that the tokens name")
    if h.name not in node.ids or h.name == server.name:
        fail("spire: %s: the provider goes on the host of an agent, and not on that of the server" % h.name)
    name, port = address_of(s.issuer)
    p = platforms([h], FAMILIES, "spire")[h.name]
    etc = ETC[PROVIDER]
    ca = authority(secrets, "spire-oidc-" + s.trust_domain)
    user.group(h, name = ACCOUNT, system = True, _become = True)
    user.user(h, name = ACCOUNT, group = ACCOUNT, system = True, home = etc, shell = p.nologin, create_home = False, _become = True)
    file.directory(h, path = etc, owner = "root", group = ACCOUNT, mode = "0750", _become = True)
    pem = certificate(h, ca, etc + "/tls.key", "root", ACCOUNT, "0640", [h.address], names = [name])
    file.content(h, path = etc + "/ca.crt", data = ca.pem, mode = "0644", _become = True)
    # it reads a new certificate by itself
    file.content(h, path = etc + "/tls.crt", data = pem, mode = "0644", _become = True)
    conf = {
        "log_level": "info",
        "domains": [name],
        "jwt_issuer": s.issuer,
        "jwks_uri": s.issuer + "/keys",
        "serving_cert_file": [{"cert_file_path": etc + "/tls.crt", "key_file_path": etc + "/tls.key", "addr": ":%d" % port}],
        "workload_api": [{"socket_path": SOCKETS["spire-agent"], "trust_domain": s.trust_domain}],
    }
    registered(server, s.trust_domain, node.selectors, entries_of([{"path": IDENTITY, "selectors": ["unix:user:" + ACCOUNT], "host": h.name}]), ids = node.ids)
    changed = any([
        software(h, p, PROVIDER, s.version),
        file.content(h, path = "%s/%s.conf" % (etc, PROVIDER), data = json.indent(json.encode(conf)) + "\n", owner = "root", group = ACCOUNT, mode = "0640", _become = True).changed,
        daemon(h, p, PROVIDER, description = "SPIRE OIDC Discovery Provider", command = "/usr/local/bin/" + PROVIDER, user = ACCOUNT, args = ["-config", "%s/%s.conf" % (etc, PROVIDER)], after = ["spire-agent"]),
    ])
    running(h, p, PROVIDER, restart = changed)
    retry(lambda: serves(h, s.issuer), attempts = 60, delay = "2s")
    return ca.pem

def serves(h, issuer):
    """Fails unless the provider of a host serves the keys, under its name and certificate.

    Args:
      h (host): the host of the provider.
      issuer (string): the address that the tokens name.

    Example:
      retry(lambda: serves(h, "https://spire.example.org:8443"), attempts = 30, delay = "2s")
    """
    name, port = address_of(issuer)
    cmd.query(h, src = "spire/scripts/keys.sh", args = [name, str(port), ETC[PROVIDER] + "/ca.crt"], _become = True)
