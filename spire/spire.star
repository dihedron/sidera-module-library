"""Makes a SPIRE trust domain: one server, its agents and the entries of workloads.

SPIRE comes from its release archive, checked against the hashes in this module.
The hosts run Debian or Ubuntu.

  node = x509pop(server, agents, "example.org")  # of //spire/x509pop.star
  domain(server, agents, node, settings("example.org"))

How an agent proves which machine it runs on is up to a node attestor, which the
caller gives: that of x509pop.star works anywhere, and other modules make those
of a platform, such as spire-lxd. It is what attestor() returns.
"""

load("@op//cmd", "cmd")
load("@op//file", "file")
load("@op//pkg", "pkg")
load("@op//service", "service")
load("@op//user", "user")
load("//platform/platform.star", "daemon", "numbers", "platforms", "running")

REQUIRES = requires(sidera = "[0.18.0,)")

TOOLS = tools(
    required = ["readlink"],
    # on the hosts of settings(workers = ...) only
    optional = ["sidera"],
    provides = provides(packages = ["tar"], tools = ["oidc-discovery-provider", "spire-agent", "spire-server", "tar"]),
)

# The families of systems that the module supports.
FAMILIES = ["debian"]
# The releases that the module knows, with the SHA-256 of their archives by processor.
RELEASES = {
    "1.15.5": {
        "amd64": "f0d1740504fc95e49860ea22dcbe878ebbfee4c9bb077c6a586ed66b9c82a62e",
        "arm64": "451baba77cba6a0b2cdd3ca8b589589418b88673867d2da7f8dac9099252b372",
    },
    "1.16.0": {
        "amd64": "7bcf5e167151a1fc58293768462b44e155ba8784214582aefa6adf18c633d1d5",
        "arm64": "ba2804905a27ca72b0478ae790b580ea26233abafac7e480bbaf54152d5c2c5b",
    },
    "1.16.1": {
        "amd64": "ee687fa253b43deab0c559390478a3973003ddbf95332eb2a32865ad83263bbd",
        "arm64": "b0510ece8986e0100b36939733d09a5af0e18cabd13348f7dfa3d39b1970b92b",
    },
    "1.17.0": {
        "amd64": "2ffa4098362be3206c59c6c9a3bea0a04ad16f72f69075e864c1559a3aafa318",
        "arm64": "4344a8ebebdcb99f87d23ce2c9cae9461fc3b80671a360ae6c4534eef56cc150",
    },
}
# The same of the archives with the discovery provider.
EXTRAS = {
    "1.15.5": {
        "amd64": "5357889cd9a2128583328251f6f9767c49ccd49d6deb94eb131554846fdd868f",
        "arm64": "73dfd276fb1b0316310b00129a962b0f58f5beafae7379bdf358ec5c7cfc0770",
    },
    "1.16.0": {
        "amd64": "b2ee7828549e46a333c5ba83541457214d1f6d886000168231aed086236137d5",
        "arm64": "95bd0838be0aa96cebc0c71fe5683ecd63f751ad4ece57f71d001c26e4a1773e",
    },
    "1.16.1": {
        "amd64": "6c88f2c09c79adcfa12ba3a0276153ee8f9b54ed5ecb3ce698e4dd8e7d801b26",
        "arm64": "f852937a1f6883b269b161241fbc952ec783767adcb9d4de6b6d3452ce2066db",
    },
    "1.17.0": {
        "amd64": "c7380c083d7937ee859bd8ea241c04ee01fc0f96dce3082404d740b91795474b",
        "arm64": "47afbaffb6b8725409403287555db41a09ec11630e9092901f3e0afe431947b2",
    },
}
# Where SPIRE publishes an archive: its version, its name, the version again and the
# processor.
ARCHIVE = "https://github.com/spiffe/spire/releases/download/v%s/%s-%s-linux-%s-musl.tar.gz"
# The program that serves the public keys of the domain (discovery.star).
PROVIDER = "oidc-discovery-provider"
# Where a host keeps the archives it downloaded, so that it does so once.
CACHE = "/var/cache/spire"
# The configuration of each program, in a directory of its own.
ETC = {"spire-server": "/etc/spire/server", "spire-agent": "/etc/spire/agent", PROVIDER: "/etc/spire/oidc"}
# What each program keeps: the server its CA, its keys and its entries, the agent its
# identity.
DATA = {"spire-server": "/var/lib/spire/server", "spire-agent": "/var/lib/spire/agent"}
# The socket of each program: the server's for its administrators, the agent's for the
# workloads.
SOCKETS = {"spire-server": "/run/spire-server/api.sock", "spire-agent": "/run/spire/agent/public/api.sock"}
# The path of the SPIFFE ID that stands for every agent of the domain: the parent of
# the entries of the workloads.
NODES = "/nodes"
# The characters that a trust domain may have.
DOMAIN = "abcdefghijklmnopqrstuvwxyz0123456789-._"
# Those of the path of a SPIFFE ID.
PATH = DOMAIN + "ABCDEFGHIJKLMNOPQRSTUVWXYZ/"
# Where a worker of sidera serve answers: identity.attest of its configuration, if it is
# not set there.
ATTEST = "/run/sidera/attest.sock"

def settings(trust_domain, version = "1.16.1", entries = [], port = 8081, agent_ttl = "1h", ca_ttl = "168h", upstream = {}, issuer = "", workers = []):
    """Collects what a trust domain needs, for domain().

    Args:
      trust_domain (string): its name, such as "example.org": the first part of every
        SPIFFE ID. It cannot change later. It need not be a name in DNS.
      version (string): the release of SPIRE, one of RELEASES.
      entries (list[dict]): the workloads, as entries_of() takes them.
      port (int): where the agents reach the server.
      agent_ttl (string): how long the identity of an agent lasts. Whoever copies a
        machine has it for that long.
      ca_ttl (string): how long a CA of the server lasts, which it replaces by itself.
        An agent that is off for longer needs another run of the course.
      upstream (map[string, dict]): an UpstreamAuthority of SPIRE, by its name, with
        its plugin_data; empty: the server's CA signs itself. No secret belongs
        here: name the file that has it.
      issuer (string): what the tokens of the domain (JWT-SVIDs) name as their
        issuer, such as "https://spire.example.org:8443": where discovery() of
        discovery.star serves the public keys. Empty: they name none.
      workers (list[string]): the names of the hosts, each with an agent, on which a
        worker of sidera serve does runs. sidera tells their agents which run a
        process is, for selectors such as "sidera:voyage:shop/deploy". It has to be
        installed there, in /usr/bin, by its package.

    Returns:
      struct: the settings, with a field for each argument; entries as entries_of()
        returns them.

    Fails:
      When the trust domain is not one, the module does not know the release, an
      entry is not right, or the issuer is no address of its own.

    Example:
      s = settings("example.org", entries = [{"path": "/web", "selectors": ["unix:user:www-data"]}])
    """
    if not trust_domain or len(trust_domain) > 255 or [c for c in trust_domain.elems() if c not in DOMAIN]:
        fail("spire: trust_domain %r: want small letters, digits, dots, - and _" % trust_domain)
    if version not in RELEASES:
        fail("spire: version %r: this module knows %s" % (version, ", ".join(RELEASES)))
    if issuer:
        address_of(issuer)
    return struct(trust_domain = trust_domain, version = version, entries = entries_of(entries), port = port, agent_ttl = agent_ttl, ca_ttl = ca_ttl, upstream = upstream, issuer = issuer, workers = workers)

def address_of(issuer):
    """Splits the address of an issuer.

    Args:
      issuer (string): such as "https://spire.example.org:8443". The port is above
        1023, as the provider is no root.

    Returns:
      tuple: the name and the port.

    Fails:
      When it is not such an address.

    Example:
      name, port = address_of("https://spire.example.org:8443")
    """
    name, _, port = issuer.removeprefix("https://").partition(":")
    if not issuer.startswith("https://") or not name or [c for c in name.elems() if c not in DOMAIN] or not port.isdigit() or len(port) > 5 or int(port) < 1024 or int(port) > 65535:
        fail("spire: issuer %r: want one such as https://spire.example.org:8443, with a port above 1023" % issuer)
    return name, int(port)

def entries_of(data):
    """Checks a list of workloads, such as one from a YAML file.

    Args:
      data (list[dict]): for each workload path, the path of its SPIFFE ID, such as
        "/web"; selectors, a list of TYPE:VALUE that all have to be true of its
        process, such as "unix:user:www-data"; and if wanted host, the name of the
        one host on which it has the identity, instead of on all with an agent; dns, a list of DNS names
        for its certificate, and ttl, how many seconds the certificate lasts.

    Returns:
      list[struct]: path, selectors, dns, ttl and host of each.

    Fails:
      For an unknown field, a path that is none or that comes twice, or a selector
      without a type. The error names the entry.

    Example:
      entries = entries_of(yaml.decode(local.read(src = "entries.yaml").out.content))
    """
    if type(data) != "list":
        fail("entries: want a list")
    out, seen = [], {NODES: True}
    for i, e in enumerate(data):
        where = "entries: number %d" % (i + 1)
        if type(e) != "dict":
            fail("%s: want path and selectors" % where)
        path, selectors, dns, ttl, on = e.get("path"), e.get("selectors"), e.get("dns", []), e.get("ttl", 0), e.get("host", "")
        unknown = [k for k in e if k not in ["path", "selectors", "dns", "ttl", "host"]]
        if unknown:
            fail("%s: unknown field %s" % (where, unknown[0]))
        if type(path) != "string" or not _is_path(path):
            fail("%s: path %r: want one such as /web/shop" % (where, path))
        if path in seen or path.startswith("/spire/"):
            fail("%s: path %s is taken" % (where, path))
        if type(selectors) != "list" or not selectors or [s for s in selectors if type(s) != "string" or not s.partition(":")[0] or not s.partition(":")[2]]:
            fail("%s (%s): selectors: want a list such as [\"unix:user:www-data\"]" % (where, path))
        if type(dns) != "list" or [d for d in dns if type(d) != "string" or not d]:
            fail("%s (%s): dns: want a list of names" % (where, path))
        if type(ttl) != "int" or ttl < 0:
            fail("%s (%s): ttl: want seconds" % (where, path))
        if type(on) != "string":
            fail("%s (%s): host: want the name of a host with an agent" % (where, path))
        seen[path] = True
        out.append(struct(path = path, selectors = selectors, dns = dns, ttl = ttl, host = on))
    return out

def _is_path(path):
    """Tells whether a string is the path of a SPIFFE ID."""
    parts = path.split("/")
    return parts[0] == "" and len(parts) > 1 and all([p and p not in [".", ".."] for p in parts[1:]]) and not [c for c in path.elems() if c not in PATH]

def attestor(name, server, agents, ids, selectors, server_cmd = "", agent_cmd = "", after = []):
    """Describes a node attestor: how an agent proves which machine it runs on.

    Args:
      name (string): its name in SPIRE, such as "x509pop".
      server (dict): its plugin_data on the server. A block in it is a list with one
        dict, as {"policy": [{"allow_privileged": False}]}: SPIRE reads it as HCL in
        JSON.
      agents (map[string, dict]): by the name of the host, its plugin_data on each
        agent.
      ids (map[string, string]): by the name of the host, the path of the SPIFFE ID
        that the server gives its agent, after the trust domain. domain() waits until
        the server knows all of them.
      selectors (list[string]): what is true of every agent of the domain and of no
        other, as TYPE:VALUE.
      server_cmd (path): the program of the plugin on the server; empty for one that
        is part of SPIRE.
      agent_cmd (path): that on the agents.
      after (list[string]): services of an agent's host to start before the agent.

    Returns:
      struct: a field for each argument.

    Example:
      node = attestor("x509pop", {"ca_bundle_path": "/etc/ca.pem"}, agents, ids, ["x509pop:subject:cn:a1"])
    """
    return struct(name = name, server = server, agents = agents, ids = ids, selectors = selectors, server_cmd = server_cmd, agent_cmd = agent_cmd, after = after)

def pick(fleet, server, agents):
    """Finds the host of the server and those of the agents, for a course.

    Args:
      fleet (fleet): ctx.fleet.
      server (string): what selects the one host of the server.
      agents (string): what selects those of the agents.

    Returns:
      tuple: the host of the server, and the list of the others.

    Fails:
      Unless there is one server, and at least one agent.

    Example:
      server, agents = pick(ctx.fleet, "group:spire-server", "group:spire-agent")
    """
    one, others = [h for h in fleet.select(server)], [h for h in fleet.select(agents)]
    if len(one) != 1:
        fail("spire: %s selects %d hosts: want one server" % (server, len(one)))
    if not others:
        fail("spire: %s selects no host for an agent" % agents)
    return one[0], others

def check(server, agents, version):
    """Refuses hosts that cannot have the release, before anything changes.

    A trust domain goes up by one minor version at a time, and an agent may be one
    behind its server, and never ahead.

    Args:
      server (host): the host of the server.
      agents (list[host]): those of the agents.
      version (string): the release.

    Returns:
      map[string, struct]: the platform of each host, as platforms() gives them.

    Fails:
      Without an agent, for a system that is not supported, and when a host has a
      newer release or one more than a minor version behind.

    Example:
      ps = check(server, agents, "1.16.1")
    """
    if not agents:
        fail("spire: no host for an agent")
    ps = platforms([server] + [h for h in agents if h.name != server.name], FAMILIES, "spire")
    allowed(server, installed(server, "spire-server"), version)
    for h in agents:
        allowed(h, installed(h, "spire-agent"), version)
    return ps

def allowed(h, have, want):
    """Fails if a host cannot go from one release to another.

    Args:
      h (host): the host, for the error.
      have (string): the release it has; empty if none.
      want (string): the one asked for.

    Fails:
      When want is older, or more than one minor version ahead.

    Example:
      allowed(h, installed(h, "spire-agent"), "1.16.1")
    """
    if not have:
        return
    a, b = numbers(have), numbers(want)
    if b < a:
        fail("spire: %s has %s, newer than %s: a downgrade is refused" % (h.name, have, want))
    if b[0] != a[0] or b[1] > a[1] + 1:
        fail("spire: %s has %s: SPIRE goes up by one minor version at a time, so not to %s" % (h.name, have, want))

def installed(h, program):
    """Tells which release a host uses.

    Args:
      h (host): the host.
      program (string): "spire-server", "spire-agent" or PROVIDER.

    Returns:
      string: the version, such as "1.16.1"; empty without the program.

    Example:
      log.info(installed(h, "spire-agent") or "none")
    """
    return cmd.query(h, src = "spire/scripts/installed.sh", args = [program]).out.stdout.strip()

def prepared(h, p, program):
    """Makes the directories of the server or of the agent, and the account of the server.

    domain() does it too. A node attestor that keeps a key or a certificate in
    ETC[program] calls it first.

    Args:
      h (host): the host.
      p (struct): its platform, from check().
      program (string): "spire-server" or "spire-agent".

    Example:
      prepared(server, ps[server.name], "spire-server")
    """
    owner = "root"
    if program == "spire-server":
        # The server needs no root. The agent does: it has no account.
        owner = "spire"
        user.group(h, name = "spire", system = True, _become = True)
        user.user(h, name = "spire", group = "spire", system = True, home = DATA[program], shell = p.nologin, create_home = False, _become = True)
    for path in ["/etc/spire", "/var/lib/spire"]:
        file.directory(h, path = path, owner = "root", group = "root", mode = "0755", _become = True)
    file.directory(h, path = ETC[program], owner = "root", group = owner, mode = "0750", _become = True)
    file.directory(h, path = DATA[program], owner = owner, group = owner, mode = "0700", _become = True)

def software(h, p, program, version):
    """Installs a program of a release on a host.

    Each release has a directory of its own in /opt, and a link in /usr/local/bin
    points to the one in use. A program that runs goes on with the old one until it
    is restarted.

    Args:
      h (host): the host.
      p (struct): its platform, from check().
      program (string): "spire-server", "spire-agent" or PROVIDER.
      version (string): the release, one of RELEASES.

    Returns:
      bool: whether the program changed.

    Fails:
      When the archive does not have the hash of the module.

    Example:
      changed = software(h, ps[h.name], "spire-agent", "1.16.1")
    """
    # Some small images have no tar.
    pkg.package(h, name = "tar", update_cache = True, _become = True)
    name, hashes = ("spire-extras", EXTRAS) if program == PROVIDER else ("spire", RELEASES)
    archive, opt = "%s/%s-%s.tar.gz" % (CACHE, name, version), "/opt/spire-" + version
    file.directory(h, path = CACHE, mode = "0755", _become = True)
    file.download(h, url = ARCHIVE % (version, name, version, p.arch), sha256 = hashes[version][p.arch], dest = archive, mode = "0644", _become = True)
    file.unpack(h, host_src = archive, dest = opt, creates = opt + "/bin/" + program, strip = 1, _become = True)
    return file.link(h, path = "/usr/local/bin/" + program, target = "%s/bin/%s" % (opt, program), force = True, _become = True).changed

def _plugin(h, command, data):
    """The configuration of an attestor, with the hash of its program if it is not SPIRE's."""
    if not command:
        return {"plugin_data": data}
    # SPIRE starts only a program with this hash: one that is replaced later is refused.
    return {"plugin_cmd": command, "plugin_checksum": file.stat(h, path = command, checksum = True).out.sha256, "plugin_data": data}

def _config(h, program, data):
    """Writes a configuration, as JSON, which SPIRE reads as well as HCL.

    A block of HCL is a list of objects in it: SPIRE misreads an object right inside
    another one."""
    # No text of a caller can end a string and begin a setting of its own.
    path = "%s/%s.conf" % (ETC[program], program.removeprefix("spire-"))
    return file.content(h, path = path, data = json.indent(json.encode(data)) + "\n", owner = "root", group = "spire" if program == "spire-server" else "root", mode = "0640", _become = True).changed

def ask(h, program, args):
    """Runs a command of a program of SPIRE through its socket, to look at it.

    Args:
      h (host): the host.
      program (string): "spire-server" or "spire-agent".
      args (list[string]): the command, which must only look: sidera runs it in a
        simulation too.

    Returns:
      string: what it prints.

    Fails:
      When the program does not run, or refuses.

    Example:
      agents = json.decode(ask(server, "spire-server", ["agent", "list", "-output", "json"]))["agents"]
    """
    return cmd.query(h, src = "spire/scripts/api.sh", args = [program, SOCKETS[program]] + args, _become = True).out.stdout

def healthy(h, program):
    """Fails unless the server or the agent of a host is ready.

    Use it with retry(), to wait for it.

    Args:
      h (host): the host.
      program (string): "spire-server" or "spire-agent".

    Example:
      retry(lambda: healthy(h, "spire-agent"), attempts = 30, delay = "2s")
    """
    ask(h, program, ["healthcheck"])

def _started(h, p, program, changed):
    """Has a program run with its present release and configuration, and waits for it."""
    running(h, p, program, restart = changed)
    retry(lambda: healthy(h, program), attempts = 60, delay = "2s")

def domain(server, agents, node, s):
    """Makes the trust domain, or brings it to its settings.

    First the server, then the agents, which get the certificate of its CA over SSH,
    and at last the entries. A change restarts the server, and one agent after
    another; workloads keep their certificates meanwhile. A second run changes
    nothing.

    Args:
      server (host): the host of the SPIRE Server. Whoever is root there can issue
        any identity of the domain.
      agents (list[host]): the hosts with an agent.
      node (struct): how the agents prove who they are, from attestor().
      s (struct): what settings() returned.

    Returns:
      map[string, string]: by the name of the host, the SPIFFE ID of each agent;
        empty in a simulation of hosts that have no server yet.

    Fails:
      Before anything changes: as check(), when an entry is for a host without an
      agent of the domain, and when a worker has no agent, or no sidera that can
      answer it. Later: when the server or an agent does
      not become ready within two minutes, or an agent has not proved who it is
      within three.

    Example:
      domain(server, agents, x509pop(server, agents, "example.org"), settings("example.org"))
    """
    lost = [e for e in s.entries if e.host and e.host not in node.ids]
    if lost:
        fail("spire: entry %s: host %s has no agent of this domain" % (lost[0].path, lost[0].host))
    for name in s.workers:
        if name not in node.ids:
            fail("spire: worker %s has no agent of this domain" % name)
    ps = check(server, agents, s.version)
    for h in agents:
        if h.name in s.workers:
            # An agent whose attestor does not start does not start either.
            cmd.query(h, src = "spire/scripts/attests.sh")
    p = ps[server.name]
    prepared(server, p, "spire-server")
    plugins = {
        "DataStore": [{"sql": {"plugin_data": {"database_type": "sqlite3", "connection_string": DATA["spire-server"] + "/datastore.sqlite3"}}}],
        "KeyManager": [{"disk": {"plugin_data": {"keys_path": DATA["spire-server"] + "/keys.json"}}}],
        "NodeAttestor": [{node.name: _plugin(server, node.server_cmd, node.server)}],
    }
    if s.upstream:
        plugins["UpstreamAuthority"] = [{k: {"plugin_data": s.upstream[k]}} for k in s.upstream]
    changed = any([
        software(server, p, "spire-server", s.version),
        _config(server, "spire-server", {
            "server": ({"jwt_issuer": s.issuer} if s.issuer else {}) | {
                "bind_address": "0.0.0.0", "bind_port": s.port, "socket_path": SOCKETS["spire-server"],
                "trust_domain": s.trust_domain, "data_dir": DATA["spire-server"], "log_level": "INFO",
                "ca_ttl": s.ca_ttl, "agent_ttl": s.agent_ttl,
            },
            "plugins": plugins,
        }),
        daemon(server, p, "spire-server", description = "SPIRE Server", command = "/usr/local/bin/spire-server", user = "spire", run_dir = "spire-server", args = ["run", "-config", ETC["spire-server"] + "/server.conf"]),
    ])
    if not installed(server, "spire-server"):
        # only in a simulation, which installs nothing
        log.info("spire: a new server: the rest needs it, and a simulation does not install it")
        return {}
    _started(server, p, "spire-server", changed)
    # Over SSH: an agent never has to trust the first server that answers.
    bundle = ask(server, "spire-server", ["bundle", "show"])
    changed = join([spawn(_agent, server, h, ps[h.name], node, s, bundle) for h in agents])
    for h, c in zip(agents, changed):
        if installed(h, "spire-agent"):
            _started(h, ps[h.name], "spire-agent", c)
    registered(server, s.trust_domain, node.selectors, s.entries, ids = node.ids)
    retry(lambda: attested(server, node.ids), attempts = 60, delay = "3s")
    return {name: "spiffe://%s%s" % (s.trust_domain, node.ids[name]) for name in node.ids}

def _agent(server, h, p, node, s, bundle):
    """Installs the agent of a host and starts nothing; tells whether it needs a restart."""
    prepared(h, p, "spire-agent")
    etc = ETC["spire-agent"]
    # The server replaces its CA from time to time, and an agent that runs follows by
    # itself: the file is for the first contact, and for an agent that has lost it.
    first = not file.stat(h, path = etc + "/bundle.pem", _become = True).out.exists or not attempt(healthy, h, "spire-agent").ok
    return any([
        software(h, p, "spire-agent", s.version),
        first and file.content(h, path = etc + "/bundle.pem", data = bundle, mode = "0644", _become = True).changed,
        _config(h, "spire-agent", {
            "agent": {
                "server_address": server.address, "server_port": s.port, "socket_path": SOCKETS["spire-agent"],
                "trust_domain": s.trust_domain, "trust_bundle_path": etc + "/bundle.pem",
                "data_dir": DATA["spire-agent"], "log_level": "INFO",
            },
            "plugins": {
                "KeyManager": [{"disk": {"plugin_data": {"directory": DATA["spire-agent"]}}}],
                "NodeAttestor": [{node.name: _plugin(h, node.agent_cmd, node.agents[h.name])}],
                # unix:path too, and no hash of every program that asks
                "WorkloadAttestor": [{"unix": {"plugin_data": {"discover_workload_path": True, "workload_size_limit": -1}}}] + (
                    # No hash of the program: an upgrade of sidera's package would stop
                    # the agent, and only root can write to /usr/bin.
                    [{"sidera": {"plugin_cmd": "/usr/bin/sidera", "plugin_args": ["serve", "--attest", ATTEST]}}] if h.name in s.workers else []
                ),
            },
        }),
        file.content(h, path = "/etc/systemd/system/spire-agent.service", data = template.render(src = "spire/templates/agent.service", after = node.after), mode = "0644", _become = True).changed,
    ])

def agents_of(server):
    """Lists the agents that the server knows.

    Args:
      server (host): the host of the server.

    Returns:
      map[string, dict]: by the path of its SPIFFE ID, what the server says of each:
        among others selectors, x509svid_expires_at and banned.

    Example:
      log.info(len(agents_of(server)))
    """
    return {a["id"]["path"]: a for a in json.decode(ask(server, "spire-server", ["agent", "list", "-output", "json"])).get("agents") or []}

def attested(server, ids):
    """Fails unless the server knows an agent for each path. Use it with retry().

    Args:
      server (host): the host of the server.
      ids (map[string, string]): by the name of the host, the path of the SPIFFE ID
        of its agent.

    Example:
      retry(lambda: attested(server, node.ids), attempts = 60, delay = "3s")
    """
    known = agents_of(server)
    missing = [name for name in ids if ids[name] not in known or known[ids[name]].get("banned")]
    if missing:
        fail("spire: no proof yet from the agents of %s: see journalctl -u spire-agent there, and -u spire-server on %s" % (", ".join(missing), server.name))

def _entry(e):
    """What counts of an entry of the server, to compare it."""
    return (
        e["spiffe_id"]["path"], e["parent_id"]["path"], sorted(["%s:%s" % (s["type"], s["value"]) for s in e.get("selectors") or []]),
        sorted(e.get("dns_names") or []), int(e.get("x509_svid_ttl") or 0),
    )

def registered(server, trust_domain, selectors, entries, ids = {}):
    """Has the server give each workload its identity, on every agent or on that of a host.

    An entry that is not in the list stays as it is, also one of an earlier run:
    delete it with spire-server entry delete.

    Args:
      server (host): the host of the server.
      trust_domain (string): the name of the domain.
      selectors (list[string]): what is true of every agent and of no other.
      entries (list[struct]): the workloads, from entries_of().
      ids (map[string, string]): by the name of the host, the path of the SPIFFE ID
        of its agent: for the entries that name a host.

    Returns:
      bool: whether something changed.

    Example:
      registered(server, "example.org", node.selectors, entries_of(data))
    """
    have = {e["id"]: _entry(e) for e in json.decode(ask(server, "spire-server", ["entry", "show", "-output", "json"])).get("entries") or []}
    changed = False
    wanted = [(NODES, "/spire/server", selectors, [], 0)] + [(e.path, ids[e.host] if e.host else NODES, e.selectors, e.dns, e.ttl) for e in entries]
    for path, parent, selectors, dns, ttl in wanted:
        # An id that the path gives: the next run finds the entry again.
        id = "sidera" + path.replace("/", ".")
        if have.get(id) == (path, parent, sorted(selectors), sorted(dns), ttl):
            continue
        args = ["-entryID", id, "-x509SVIDTTL", str(ttl)]
        args += ["-spiffeID", "spiffe://%s%s" % (trust_domain, path), "-parentID", "spiffe://%s%s" % (trust_domain, parent)]
        for flag, values in [("-selector", selectors), ("-dns", dns)]:
            for v in values:
                args += [flag, v]
        cmd.sh(server, src = "spire/scripts/entry.sh", args = [SOCKETS["spire-server"], "update" if id in have else "create"] + args, _become = True)
        changed = True
    return changed
