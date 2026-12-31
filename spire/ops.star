"""Looks after a trust domain made by spire.star.

status() says how it is, upgrade() moves it to a newer release of SPIRE, and
uninstall() removes it, and its data only if it is told to. All take the host of
the server and those of the agents.
"""

load("@op//cmd", "cmd")
load("@op//file", "file")
load("@op//service", "service")
load("//platform/platform.star", "platforms", "removed")
load("//spire/discovery.star", "serves")
load("//spire/spire.star", "CACHE", "DATA", "ETC", "FAMILIES", "PROVIDER", "RELEASES", "agents_of", "check", "healthy", "installed", "software")

REQUIRES = requires(sidera = "[0.18.0,)")

TOOLS = tools(required = ["readlink", "systemctl"])

def config_of(h, program):
    """Reads the configuration that a program has on a host.

    Args:
      h (host): the host.
      program (string): "spire-server", "spire-agent" or PROVIDER.

    Returns:
      dict: the configuration, as domain() wrote it; empty without one.

    Example:
      port = config_of(server, "spire-server")["server"]["bind_port"]
    """
    path = "%s/%s.conf" % (ETC[program], program.removeprefix("spire-"))
    text = cmd.query(h, script = '[ ! -e "$1" ] || cat "$1"', args = [path], _become = True).out.stdout
    return json.decode(text) if text else {}

def trust_domain_of(h, program = "spire-server"):
    """Tells the trust domain that a host is set up for.

    Args:
      h (host): the host.
      program (string): "spire-server" or "spire-agent".

    Returns:
      string: the name; empty if the host has no such configuration.

    Example:
      log.info(trust_domain_of(server))
    """
    return config_of(h, program).get(program.removeprefix("spire-"), {}).get("trust_domain", "")

def provider_of(agents):
    """Finds the host of the discovery provider.

    Args:
      agents (list[host]): the hosts of the agents.

    Returns:
      list[host]: those that have one: usually one, or none.

    Example:
      hosts = provider_of(agents)
    """
    return [h for h in agents if installed(h, PROVIDER)]

def status(server, agents):
    """Says how the server and each agent are; changes nothing.

    Args:
      server (host): the host of the server.
      agents (list[host]): those of the agents.

    Returns:
      dict: trust_domain; server, with version and ready; agents, by the name of the
        host, each with version and ready; discovery, by the name of the host, the
        version of the discovery provider and whether it serves the keys; and attested, what the server says of each
        agent it knows, by its SPIFFE ID: selectors, expires (in seconds since 1970)
        and banned. attested is empty while the server is not ready.

    Example:
      log.info(json.encode(status(server, agents)))
    """
    one = lambda h, program: {"version": installed(h, program), "ready": attempt(healthy, h, program).ok}
    said = dict(join([spawn(lambda h: (h.name, one(h, "spire-agent")), h) for h in agents]))
    out = {"trust_domain": trust_domain_of(server), "server": one(server, "spire-server"), "agents": said, "discovery": {}, "attested": {}}
    for h in provider_of(agents):
        conf = config_of(h, PROVIDER)
        out["discovery"][h.name] = {"version": installed(h, PROVIDER), "ready": "jwt_issuer" in conf and attempt(serves, h, conf["jwt_issuer"]).ok}
    if out["server"]["ready"]:
        known = agents_of(server)
        out["attested"] = {
            "spiffe://%s%s" % (out["trust_domain"], path): {
                "selectors": sorted(["%s:%s" % (s["type"], s["value"]) for s in known[path].get("selectors") or []]),
                "expires": int(known[path].get("x509svid_expires_at") or 0),
                "banned": bool(known[path].get("banned")),
            }
            for path in known
        }
    return out

def upgrade(server, agents, version):
    """Moves the trust domain to a newer release: the server, agent after agent, the provider.

    Workloads keep their certificates while an agent restarts. A run that broke off
    goes on where it was. There is no way back: the database of the server may not
    open with an older release.

    Args:
      server (host): the host of the server.
      agents (list[host]): the hosts of all the agents.
      version (string): the release to have, one of RELEASES, at most one minor
        version ahead.

    Returns:
      map[string, string]: by the name of the host, the release it had.

    Fails:
      Before anything changes: as check(), and when a program is not installed, or
      not ready. Later: when one does not come back within two minutes; the next ones
      stay as they are.

    Example:
      upgrade(server, agents, "1.16.1")
    """
    if version not in RELEASES:
        fail("spire: version %r: this module knows %s" % (version, ", ".join(RELEASES)))
    ps = check(server, agents, version)
    todo = [(server, "spire-server")] + [(h, "spire-agent") for h in agents]
    before = {}
    for h, program in todo:
        have = installed(h, program)
        if not have:
            fail("spire: %s has no %s" % (h.name, program))
        before[h.name] = before.get(h.name) or have
        # One that a run left with the new release and never came back is taken on.
        if have != version:
            healthy(h, program)
    for h, program in todo:
        changed = software(h, ps[h.name], program, version)
        # not changed and not ready: of a run that broke off before the restart
        if not changed and attempt(_runs, h, program, version).ok:
            continue
        if service.restart(h, name = program, _become = True).skipped:
            continue
        retry(lambda: _runs(h, program, version), attempts = 60, delay = "2s")
    for h in provider_of(agents):
        issuer = config_of(h, PROVIDER)["jwt_issuer"]
        if not software(h, ps[h.name], PROVIDER, version) and attempt(serves, h, issuer).ok:
            continue
        if not service.restart(h, name = PROVIDER, _become = True).skipped:
            retry(lambda: serves(h, issuer), attempts = 60, delay = "2s")
    return before

def _runs(h, program, version):
    """Fails unless a program is ready, and is of a release: not only its link."""
    healthy(h, program)
    exe = cmd.query(h, script = 'readlink "/proc/$(systemctl show -p MainPID --value "$1")/exe"', args = [program], _become = True).out.stdout.strip()
    if not exe.startswith("/opt/spire-%s/" % version):
        fail("spire: %s on %s still runs %s" % (program, h.name, exe))

def uninstall(server, agents, data = False, confirm = ""):
    """Removes SPIRE and its services from the hosts.

    The configuration and the data stay, so that domain() makes the same trust domain
    of them again; with data they go too, for good: the CA, its keys and the entries.
    The accounts stay: spire, and that of the provider.

    Args:
      server (host): the host of the server.
      agents (list[host]): the hosts of the agents.
      data (bool): delete the configuration, the data and the keys too.
      confirm (string): with data, the name of the trust domain.

    Fails:
      Before anything changes: with data, when confirm is not the trust domain of the
      server, and when a host runs a system that is not supported.

    Example:
      uninstall(server, agents)
    """
    if data:
        domain = trust_domain_of(server)
        # A host without a configuration has nothing that the name could protect.
        if domain and confirm != domain:
            fail("spire: this deletes the CA and the entries of %s for good: give confirm = %r" % (domain, domain))
    hosts = [server] + [h for h in agents if h.name != server.name]
    ps = platforms(hosts, FAMILIES, "spire")

    def gone(h, program):
        """Removes one program from a host."""
        removed(h, ps[h.name], program)
        file.absent(h, path = "/usr/local/bin/" + program, _become = True)
        for path in [ETC[program]] + ([DATA[program]] if program in DATA else []) if data else []:
            file.absent(h, path = path, recurse = True, _become = True)

    for h in provider_of(agents):
        gone(h, PROVIDER)
    join([spawn(gone, h, "spire-agent") for h in agents])
    gone(server, "spire-server")
    # What the two share, once neither needs it. Those of earlier releases too.
    for h in hosts:
        # /run/spire: where the agent's plugins keep what they need for a moment
        for path in cmd.query(h, src = "spire/scripts/releases.sh").out.stdout.split() + [CACHE, "/run/spire"]:
            file.absent(h, path = path, recurse = True, _become = True)
