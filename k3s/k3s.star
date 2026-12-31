"""Makes a cluster of k3s, which is Kubernetes in one program.

One server keeps its data in SQLite, and three or five in the etcd that is part of
k3s. Agents, which only run workloads, are any number. The hosts run Debian,
Ubuntu, a RHEL-like system or Alpine, in any mix.

  cluster(servers, agents, settings())

The program is the file of the release, checked against a hash that the module
holds; no script from the web runs. ops.star looks at a cluster, takes nodes out
and back, upgrades and removes it.
"""

load("@op//cmd", "cmd")
load("@op//facts", "facts")
load("@op//file", "file")
load("@op//local", "local")
load("@op//pkg", "pkg")
load("@op//service", "service")
load("//platform/platform.star", "DEFINITIONS", "numbers", "platforms", "running")
load("//redhat/redhat.star", "repository")

REQUIRES = requires(sidera = "[0.18.0,)")

TOOLS = tools(
    required = ["grep", "sleep", "modprobe", "mount", "readlink", "sort", "umount", "uname"],
    # bash, or wget on Alpine, to try ports; dnf and restorecon on Enterprise Linux
    optional = ["bash", "dnf", "restorecon", "wget"],
    provides = provides(packages = ["container-selinux", "iptables", "k3s-selinux", "kernel-modules-extra*"], tools = ["k3s", "ping"]),
)

# The families of systems that the module supports: containers need Linux.
FAMILIES = ["alpine", "debian", "redhat"]
# Where k3s publishes a release; %s is its tag.
RELEASES = "https://github.com/k3s-io/k3s/releases/download/%s/"
# Where a node keeps its settings and its tokens.
ETC = "/etc/rancher/k3s"
# Where a node keeps its data, those of the cluster on a server.
DATA = "/var/lib/rancher/k3s"
# The program.
PROGRAM = "/usr/local/bin/k3s"

# The SHA-256 of what k3s published, for each release that the module knows, the
# newest last: the program and the images of its own parts, for each processor.
HASHES = {
    "1.35.12+k3s1": {
        "amd64": "441bc6a6df0a6a6dae20a7519ac574b4c460676c5e910bdfe4e4218c74e33d24",
        "arm64": "9897d9a2f17870384a4360368b9b73d1ab15b719d870c2c6d750ccba6267e333",
        "amd64-images": "f4d8b877350eac327e5851826317efc9e884339d558bc842d28a112f4230b3e6",
        "arm64-images": "8b331d24f6e62c1fb3f749c76b7d209f5e32632f2f0c0faf018cba6609aa3ad7",
    },
    "1.36.8+k3s1": {
        "amd64": "6f549a6b19f92a3626de9490ac63ae5286504e42de05aca58de85a7d95ac0ae8",
        "arm64": "dff6dde891bb7f08b23b78380e000514688c02253843a3790e3ea917ddb1c233",
        "amd64-images": "f4d8b877350eac327e5851826317efc9e884339d558bc842d28a112f4230b3e6",
        "arm64-images": "896066f0ed87c568a1e21276fa561a73a113813ac5715d53ef6076135aba463f",
    },
    "1.37.4+k3s1": {
        "amd64": "ad6b0a993104a25431e33689048daa021c446e0dbe084da22ab3efe4cea65107",
        "arm64": "01b36617b995c4f796072a711c52eb82631cb7340e0de07884b80ff6125118f0",
        "amd64-images": "9bd1081c012605c23abab108706f6b6e6a21901018c7525ae189893dbfe7dc08",
        "arm64-images": "4aa44e292d7f1cc3b55d9f1973dee4112302915a43f65c336ed9ae3ca021120a",
    },
}
# The release that a new cluster gets: the newest that the module knows.
VERSION = "1.37.4+k3s1"

# The parts of k3s that a cluster can go without.
PARTS = ["local-storage", "metrics-server", "servicelb", "traefik"]
# The settings of k3s that the module writes itself, or that would undo what it does.
OWN = [
    "agent-token", "agent-token-file", "cluster-cidr", "cluster-init", "cluster-reset", "cluster-reset-restore-path",
    "data-dir", "datastore-endpoint", "disable", "disable-etcd", "etcd-snapshot-retention", "etcd-snapshot-schedule-cron",
    "flannel-backend", "node-ip", "node-name", "secrets-encryption", "selinux", "server", "service-cidr", "tls-san",
    "token", "token-file",
]
# How many agents join at once: k3s recommends no more than 50.
AT_ONCE = 20

def settings(name = "k3s", version = "", hashes = {}, address = "", disable = [], encrypt = False, taint = False,
             pods = "10.42.0.0/16", services = "10.43.0.0/16", snapshots = "0 */12 * * *", keep = 5, config = {},
             airgap = False, small = False, token = None, agent_token = None, secrets = "secrets", backup_taken = False):
    """Collects what a cluster needs, for cluster().

    Without tokens the cluster makes its own, in the directory SECRETS/k3s-NAME of
    the project. Whoever has the token of the servers is administrator of the
    cluster, and can open its snapshots: keep it, as no snapshot can be restored
    without it, and keep it apart from them.

    Args:
      name (string): the name of the cluster, of letters, digits and -. It keeps a
        host from getting into another cluster by mistake.
      version (string): the release, such as "1.37.4"; empty: VERSION for a new
        cluster, and what it has for one that is there.
      hashes (map[string, string]): for a release that is not in HASHES, the SHA-256
        of its program, by the processor: "amd64", "arm64"; with airgap also those of
        the images, "amd64-images" and "arm64-images".
      address (string): a name or an address of the API that survives a server, such
        as that of a load balancer. It goes into the certificate of the API.
      disable (list[string]): the PARTS of k3s to leave out.
      encrypt (bool): encrypt the traffic between nodes with WireGuard.
      taint (bool): keep workloads off the servers.
      pods (string): the network of the pods. It cannot change later.
      services (string): the network of the services. It cannot change later.
      snapshots (string): when etcd is saved, as in cron. The snapshots are on the
        servers, so they are no backup.
      keep (int): how many snapshots each server keeps.
      config (map[string, any]): other settings of k3s, as in its config.yaml, for
        all nodes: an agent skips what is for servers only. No secrets: put those in
        a file of /etc/rancher/k3s/config.yaml.d on the host.
      airgap (bool): bring the images of k3s's own parts too, for hosts without a way
        to the internet.
      small (bool): take hosts with less memory than k3s asks for.
      token (optional[secret]): the token of the servers; None: the course makes one.
        Neither token can change later: k3s would not start again.
      agent_token (optional[secret]): the token of the agents, another one; None: the
        course makes one.
      secrets (string): the directory of the project for what the course makes.
      backup_taken (bool): when a cluster of one server gets two or four more, and its
        SQLite becomes etcd as it restarts: say that there is a backup, as there is no
        other way back. That is a copy of /var/lib/rancher/k3s/server, taken while k3s
        is stopped, and the token.

    Returns:
      struct: the settings, with a field for each argument.

    Fails:
      When a value cannot be one: a name, a part or a setting that the module writes
      itself.

    Example:
      s = settings(address = "k8s.example.com", disable = ["traefik"], config = {"kubelet-arg": ["max-pods=200"]})
    """
    if not re.match(r"[A-Za-z0-9][A-Za-z0-9-]*$", name):
        fail("k3s: name %r: want letters, digits and -" % name)
    wrong = [d for d in disable if d not in PARTS]
    if wrong:
        fail("k3s: disable: %s: want some of %s" % (", ".join(wrong), ", ".join(PARTS)))
    wrong = [k for k in config if k in OWN]
    if wrong:
        fail("k3s: config: %s: the module writes this itself" % ", ".join(wrong))
    for net in [pods, services]:
        if not re.match(r"[0-9]{1,3}(\.[0-9]{1,3}){3}/[0-9]{1,2}$", net):
            fail("k3s: network %r: want one such as 10.42.0.0/16" % net)
    if address and not re.match(r"[A-Za-z0-9][A-Za-z0-9.-]*$", address):
        fail("k3s: address %r: want a name or an address, without a port" % address)
    if keep < 1:
        fail("k3s: keep %d: want one snapshot at least" % keep)
    if bool(token) != bool(agent_token):
        fail("k3s: give both tokens, or none")
    if version:
        full(version)
    return struct(
        name = name, version = version, hashes = hashes, address = address, disable = sorted(disable), encrypt = encrypt, taint = taint,
        pods = pods, services = services, snapshots = snapshots, keep = keep, config = config, airgap = airgap, small = small,
        token = token, agent_token = agent_token, secrets = secrets, backup_taken = backup_taken,
    )

def full(version):
    """Gives a version of k3s its whole name.

    Args:
      version (string): "1.37.4", "v1.37.4+k3s1" or "1.37.4+k3s1".

    Returns:
      string: "1.37.4+k3s1"; a version of Kubernetes alone means the first k3s of it.

    Fails:
      When it is not three numbers, with +k3s and a number or without.

    Example:
      full("1.37.4")   # "1.37.4+k3s1"
    """
    v = version.removeprefix("v")
    if not re.match(r"[0-9]+\.[0-9]+\.[0-9]+(\+k3s[0-9]+)?$", v):
        fail("k3s: version %r: want one such as 1.37.4 or 1.37.4+k3s1" % version)
    return v if "+" in v else v + "+k3s1"

def order(version):
    """Splits a version of k3s into numbers, which compare as versions do.

    Args:
      version (string): such as "1.37.4+k3s1".

    Returns:
      list[int]: such as [1, 37, 4, 1].

    Example:
      order("1.37.4+k3s2") > order("1.37.4+k3s1")   # True
    """
    return numbers(full(version).replace("+k3s", "."))

def unit(server):
    """Names the service of a node, as k3s does.

    Args:
      server (bool): whether the node is a server.

    Returns:
      string: "k3s" on a server, "k3s-agent" on an agent.

    Example:
      service.restart(h, name = unit(True), _become = True)
    """
    return "k3s" if server else "k3s-agent"

def look(hosts, encrypt = False):
    """Finds out how each host is, before anything changes.

    Args:
      hosts (list[host]): the hosts.
      encrypt (bool): whether the nodes will use WireGuard.

    Returns:
      map[string, struct]: by the name of the host: cluster, the name of the cluster
        that the module put it in; foreign, the files of a k3s that the module did not
        make; version, of the program; server, whether it has the data of a server;
        joined, whether it was a node already; etcd; images; founder and server_was,
        network_was and services_was, of its settings; ports, those of k3s that
        something listens on; selinux; missing, the kernel's modules that are not there;
        kernel; extra, whether a package has them; clock; memory in MB; and address,
        where other nodes reach it.

    Example:
      seen = look(hosts)
    """
    return {h.name: s for h, s in zip(hosts, join([spawn(_look, h, encrypt) for h in hosts]))}

def _look(h, encrypt):
    """Looks at one host, as look() says."""
    f = facts.gather(h, subsets = ["hardware", "net"]).out
    got = {}
    for line in cmd.query(h, src = "k3s/scripts/look.sh", args = ["yes" if encrypt else "no"], _become = True).out.stdout.splitlines():
        key, _, value = line.partition(" ")
        got.setdefault(key, []).append(value)
    one = lambda key: got.get(key, [""])[0]
    v4 = [a for a in f.net.addresses if a.family == "ipv4"]
    # a host in a cloud is often known by an address that it does not have itself
    own = [a.address for a in v4 if a.address == h.address] or [a.address for a in v4 if a.interface == one("interface")]
    if not own:
        fail("k3s: %s: no IPv4 address, and no default route: k3s needs both" % h.name)
    return struct(
        cluster = one("cluster"), foreign = got.get("foreign", []), version = one("version"), server = bool(one("server")), joined = bool(one("joined")),
        etcd = bool(one("etcd")), images = bool(one("images")), founder = bool(one("founder")), server_was = one("server_was"),
        network_was = one("cluster-cidr_was"), services_was = one("service-cidr_was"), ports = got.get("port", []), selinux = bool(one("selinux")),
        missing = one("missing"), kernel = one("kernel"), extra = bool(one("extra")), clock = int(one("clock")), memory = f.hardware.memory_mb, address = own[0],
    )

def cluster(servers, agents, s):
    """Makes the cluster, brings it to its settings, or adds hosts that are new.

    All hosts are looked at before any changes. Then each gets the program, the first
    server starts alone, the others join one at a time, and the agents in groups of
    AT_ONCE. At the end every node is ready, and new ones reach the others through the
    network of the pods. A second run changes nothing. A changed setting restarts k3s
    on one node after another, while the containers go on. When no server runs, as after
    uninstall(), those that have the data start together: one alone has no majority.

    It does not upgrade: upgrade() of ops.star does. It takes no node out either:
    remove() does, for one that is no longer in the fleet.

    Args:
      servers (list[host]): 1, 3 or 5 hosts. A cluster of one stops while it restarts.
      agents (list[host]): any number of others, also none.
      s (struct): what settings() returned.

    Returns:
      string: the address of the API, "https://ADDRESS:6443".

    Fails:
      Before any host changes: for another number of servers, a host that cannot be a
      node, one with a k3s of somebody else or of another cluster, a port that is in
      use or that a firewall closes, another version, network or token than the cluster has,
      or one server that becomes several without backup_taken.
      Later, when a node is not ready within five minutes; those after it stay as they
      are.

    Example:
      cluster(ctx.fleet.select("group:k3s-server"), ctx.fleet.select("group:k3s-agent"), settings())
    """
    hosts = servers + agents
    if len(servers) not in [1, 3, 5]:
        fail("k3s: %d servers: want 1, 3 or 5: an even number survives no more failures than one less" % len(servers))
    if len({h.name: True for h in hosts}) != len(hosts):
        fail("k3s: a host is a server and an agent: servers run workloads too")
    if s.taint and not agents:
        fail("k3s: taint keeps workloads off the servers, and there is no agent to run them")
    for h in hosts:
        # the name of a node is one of DNS
        if not re.match(r"[a-z0-9]([a-z0-9.-]{0,61}[a-z0-9])?$", h.name):
            fail("k3s: %s cannot be the name of a node: want lower-case letters, digits, . and -" % h.name)
    ps = platforms(hosts, FAMILIES, "k3s")
    seen = look(hosts, s.encrypt)
    version = _version(hosts, seen, s)
    _refuse(servers, agents, seen, s)
    fetch = {h.name: release(ps[h.name], version, s.hashes, s.airgap) for h in hosts}  # each with a hash, before any host changes
    new = [h for h in hosts if not seen[h.name].joined]
    if new:
        _ways(servers, hosts, new, seen, ps)
    if not s.token:
        for n in ["server-token", "agent-token"]:
            local.password(dest = "%s/k3s-%s/%s" % (s.secrets, s.name, n), length = 48)

    tokens = {n: t or secret("file:%s/k3s-%s/%s-token" % (s.secrets, s.name, n)) for n, t in [("server", s.token), ("agent", s.agent_token)]}
    old = [(h, f, tokens[n]) for h in hosts if seen[h.name].joined for f, n in ([("token", "server"), ("agent-token", "agent")] if h in servers else [("token", "agent")])]
    same = join([spawn(lambda h, f, t: attempt(lambda: cmd.ensure(h, src = "k3s/scripts/token.sh", args = [ETC + "/" + f], secret_env = {"TOKEN": t}, _become = True)), *o) for o in old])
    wrong = ["%s (%s/%s)%s" % (o[0].name, ETC, o[1], "" if r.error.kind == "precondition" else ": " + r.error.message) for o, r in zip(old, same) if not r.ok]
    if wrong:
        fail("k3s: the tokens cannot change, as no server would start again. Put back those in %s/k3s-%s, or give those of the cluster. Others are on %s" % (s.secrets, s.name, ", ".join(wrong)))

    # The program and all it needs: this starts nothing.
    fresh = dict(zip([h.name for h in hosts], join([spawn(_prepare, h, ps[h.name], seen[h.name], fetch[h.name], s) for h in hosts])))
    # The first server: the one that the others joined once, or that has the data.
    first = ([h for h in servers if seen[h.name].founder] or [h for h in servers if seen[h.name].server] or servers)[0]
    # those that are in the cluster already: none restarts unless the others can do without it
    owners = [h for h in servers if seen[h.name].joined]
    together = len(owners) > 1 and not any([r.ok for r in join([spawn(lambda h: attempt(nodes, h), h) for h in owners])])
    there = lambda h: file.stat(h, path = PROGRAM, _become = True).out.exists

    def start(h, changed, server):
        if server and changed and seen[h.name].joined and len(owners) > 1 and not together:
            steady(owners, h.name)
        running(h, ps[h.name], unit(server), restart = changed)
        # a server that runs answers itself, while the others may say so of one that does not
        via = h if server else first
        # a simulation has nothing to wait for on a host that has no k3s yet
        if there(h):
            wait(via, h.name)

    kw = dict(ps = ps, seen = seen, s = s, tokens = tokens)
    founder = len(servers) > 1 or seen[first.name].etcd
    hosted = {"https://%s:6443" % seen[h.name].address: h.name for h in servers if seen[h.name].server or h.name == first.name}
    authority = lambda: file.stat(first, path = DATA + "/server/tls/server-ca.crt", checksum = True, _become = True).out
    if together:
        # etcd waits for the majority, so no server gets ready before the others start
        log.info("k3s: no server runs: starting %s together" % ", ".join([h.name for h in owners]))
        joins = dict(kw, first = first, ca = authority().sha256, hosted = hosted)
        changed = [_write(h, founder = founder, **(kw if h.name == first.name else joins)) or fresh[h.name] for h in owners]
        join([spawn(lambda h, c: running(h, ps[h.name], unit(True), restart = c), h, c) for h, c in zip(owners, changed)])
        fresh.update({h.name: False for h in owners})
    start(first, _write(first, founder = founder, **kw) or fresh[first.name], True)
    ca = authority()
    if not there(first):
        # only in a simulation, which starts nothing: there is no cluster to join
        log.info("k3s: a new cluster: the rest needs the first server, which a simulation does not start")
        return _api(first, s)
    # Each other server changes the majority of etcd, so one at a time.
    kw.update(first = first, ca = ca.sha256, hosted = hosted)
    for h in servers:
        if h.name != first.name:
            start(h, _write(h, **kw) or fresh[h.name], True)
    for i in range(0, len(agents), AT_ONCE):
        group = agents[i:i + AT_ONCE]
        changed = join([spawn(lambda h: _write(h, server = False, **kw) or fresh[h.name], h) for h in group])
        # those that run restart in turn; the others start together
        turn = [h for h, c in zip(group, changed) if c and seen[h.name].joined]
        join([spawn(lambda h: start(h, False, False), h) for h in group if h not in turn])
        for h in turn:
            start(h, True, False)
    for h in servers:
        cmd.ensure(first, src = "k3s/scripts/taint.sh", args = [h.name, "yes" if s.taint else "no"], _become = True)
    if len(hosts) > 1 and all([there(h) for h in new]):
        _overlay(hosts, first)
    strangers = [n.name for n in nodes(first) if n.name not in [h.name for h in hosts]]
    if strangers:
        log.warn("k3s: in the cluster, and not among the hosts: %s" % ", ".join(strangers))
    return _api(first, s)

def _api(first, s):
    """The address of the API."""
    return "https://%s:6443" % (s.address or first.address)

def _version(hosts, seen, s):
    """Chooses the release: that of the cluster, or for a new one that of the settings."""
    have = sorted({seen[h.name].version: True for h in hosts if seen[h.name].joined and seen[h.name].version})
    if len(have) > 1:
        fail("k3s: the nodes have %s: an upgrade broke off: run upgrade.star again" % " and ".join(have))
    if not have:
        return full(s.version or VERSION)
    if s.version and full(s.version) != have[0]:
        fail("k3s: the cluster has %s: upgrade.star moves it to %s" % (have[0], full(s.version)))
    return have[0]

def _refuse(servers, agents, seen, s):
    """Fails with all that keeps the hosts from being nodes."""
    wrong = []
    clocks = sorted([seen[h.name].clock for h in servers + agents])
    if clocks[-1] - clocks[0] > 60:
        wrong.append("the clocks differ by %d seconds: certificates need the right time" % (clocks[-1] - clocks[0]))
    for h in servers + agents:
        x = seen[h.name]
        server = h in servers
        if x.foreign:
            wrong.append("%s has a k3s that this module did not make: %s" % (h.name, ", ".join(x.foreign)))
        if x.cluster and x.cluster != s.name:
            wrong.append("%s is in the cluster %s" % (h.name, x.cluster))
        if x.joined and x.server != server:
            wrong.append("%s is %s in the cluster: take it out first, with remove.star" % (h.name, "a server" if x.server else "an agent"))
        # what the kernel keeps is not in the number
        need = 1700 if server else 440
        if x.memory < need and not s.small:
            wrong.append("%s has %d MB of memory: want %s, or small=true" % (h.name, x.memory, "2 GB" if server else "512 MB"))
        if x.missing and not x.extra:
            wrong.append("%s runs the kernel %s without the modules %s: restart it into the newest one of its system" % (h.name, x.kernel, x.missing))
        if not x.joined:
            used = [p for p in x.ports if server or p == "10250"]
            if used and not x.version:
                wrong.append("%s: something listens on %s, which k3s needs" % (h.name, ", ".join(used)))
        for was, now, what in [(x.network_was, s.pods, "pods"), (x.services_was, s.services, "services")]:
            if x.server and was and was != now:
                wrong.append("%s: the network of the %s is %s, and cannot become %s" % (h.name, what, was, now))
    owners = [h for h in servers if seen[h.name].server]
    if len(servers) > 1 and len(owners) == 1 and not seen[owners[0].name].etcd and not s.backup_taken:
        wrong.append("%s keeps the cluster in SQLite, and several servers need etcd: take a backup, then say so with backup_taken" % owners[0].name)
    if len(servers) == 1 and owners and seen[owners[0].name].etcd:
        # etcd stays: k3s has no way back to SQLite
        log.info("k3s: one server is left, with etcd")
    if wrong:
        fail("k3s: " + "; ".join(wrong))

def release(p, version, hashes = {}, images = False):
    """Finds the files of a release for a processor, with their hashes.

    Args:
      p (struct): the platform of the host, from platforms().
      version (string): the release, by its whole name.
      hashes (map[string, string]): for one that is not in HASHES, as in settings().
      images (bool): the images of k3s's own parts too.

    Returns:
      map[string, struct]: "program", and "images" or not, each with url, file and
        sha256.

    Fails:
      When a hash is not known.

    Example:
      release(ps[h.name], "1.37.4+k3s1")
    """
    known = dict(HASHES.get(version, {}))
    known.update(hashes)
    base = RELEASES % ("v" + version.replace("+", "%2B"))
    want = {"program": (p.arch, "k3s" if p.arch == "amd64" else "k3s-" + p.arch)}
    if images:
        want["images"] = (p.arch + "-images", "k3s-airgap-images-%s.tar.zst" % p.arch)
    out = {}
    for what, (key, name) in want.items():
        if not re.match(r"[0-9a-f]{64}$", known.get(key, "")):
            fail("k3s: the module does not know the hash of %s %s: give it as %s, from the page of the release" % (name, version, key))
        out[what] = struct(url = base + name, file = name, sha256 = known[key], version = version)
    return out

def _ways(servers, hosts, new, seen, ps):
    """Fails unless the TCP ports that k3s needs are open between the nodes.

    It asks only where one of the two is new.
    """
    def tries(h):
        ports = []
        for t in hosts:
            if t.name == h.name or (h not in new and t not in new):
                continue
            to = [10250]
            if t in servers:
                to += [6443] + ([2379, 2380] if h in servers else [])
            ports += ["%s:%d" % (seen[t.name].address, port) for port in to]
        if not ports:
            return []
        if ps[h.name].family == "alpine":
            r = cmd.query(h, src = "k3s/scripts/ways.sh", args = ports)
        else:
            # not in a simulation, as only this operation has bash run a script
            r = cmd.sh(h, src = "k3s/scripts/ways.bash.sh", args = ports, interpreter = "bash")
        return [] if r.skipped else [(h.name, p) for p in ports if p not in r.out.stdout.split()]

    name = {seen[h.name].address: h.name for h in hosts}
    closed = ["from %s to %s, port %s/tcp" % (a, name[to.split(":")[0]], to.split(":")[1]) for found in join([spawn(tries, h) for h in hosts]) for a, to in found]
    if closed:
        fail("k3s: the way is closed %s: the manual lists the ports" % "; ".join(closed))

def _prepare(h, p, x, fetch, s):
    """Brings a host all that k3s needs, and starts nothing. Returns whether the program is new."""
    file.directory(h, path = "/etc/rancher", mode = "0755", _become = True)
    file.directory(h, path = ETC, mode = "0755", _become = True)
    # says whose k3s this is, before there is any of it
    file.content(h, path = ETC + "/sidera", data = s.name + "\n", mode = "0644", _become = True)
    if x.selinux and p.family == "redhat":
        # Rancher has one directory for 9, whose policy holds on 10 too
        repository(h, name = "rancher-k3s", title = "Rancher K3s (stable)", baseurl = "https://rpm.rancher.io/k3s/stable/common/centos/9/noarch", key = "k3s/keys/rancher.asc")
        for n in ["container-selinux", "k3s-selinux"]:
            pkg.package(h, name = n, _become = True, _timeout = "10m")
    if x.missing:
        # the exact version, as the modules of another kernel are of no use; an update
        # of the kernel brings the next one
        pkg.package(h, name = "kernel-modules-extra-" + x.kernel, _become = True, _timeout = "10m")
    if p.init == "openrc":
        service.service(h, name = "cgroups", state = "started", enabled = True, _become = True)
        # those that k3s brings want ip_tables, which the kernel of Alpine has no more;
        # it takes the ones of the system where there are any
        pkg.package(h, name = "iptables", update_cache = True, _become = True)
    return program(h, p, x.selinux, fetch)

def program(h, p, selinux, fetch):
    """Puts the program of a release on a host, and its images if they are asked for.

    The file takes the place of the old one in one step: k3s goes on with what it
    runs until it restarts.

    Args:
      h (host): the host.
      p (struct): its platform, from platforms().
      selinux (bool): whether the host has SELinux.
      fetch (map[string, struct]): the files, from release().

    Returns:
      bool: whether something changed.

    Fails:
      When a file does not have the hash.

    Example:
      program(h, ps[h.name], False, release(ps[h.name], "1.37.4+k3s1"))
    """
    changed = file.download(h, url = fetch["program"].url, sha256 = fetch["program"].sha256, dest = PROGRAM, mode = "0755", _become = True, _timeout = "15m").changed
    # for the data that stay when the program goes: an older one must not open them
    file.content(h, path = ETC + "/version", data = fetch["program"].version + "\n", mode = "0644", _become = True)
    labels = [PROGRAM]
    if "images" in fetch:
        images = DATA + "/agent/images"
        path = ""
        for d in images.split("/")[1:]:
            path += "/" + d
            if path not in ["/var", "/var/lib"]:
                file.directory(h, path = path, _become = True)
        i = fetch["images"]
        changed = file.download(h, url = i.url, sha256 = i.sha256, dest = images + "/" + i.file, mode = "0644", _become = True, _timeout = "30m").changed or changed
        labels.append(images)
    if selinux and p.family == "redhat":
        cmd.ensure(h, src = "k3s/scripts/label.sh", args = labels, _become = True)
    return changed

def _write(h, ps, seen, s, tokens, server = True, founder = False, first = None, ca = "", hosted = {}):
    """Writes the settings, the tokens and the service of a node. Returns whether any changed.

    Without first it is the first server itself, and founder says that it has etcd.
    """
    p, x, name = ps[h.name], seen[h.name], unit(server)
    c = {"node-name": h.name, "node-ip": x.address, "token-file": ETC + "/token"}
    if x.selinux and p.family == "redhat":
        c["selinux"] = True
    if server:
        c.update({
            "agent-token-file": ETC + "/agent-token", "cluster-cidr": s.pods, "service-cidr": s.services, "secrets-encryption": True,
            "flannel-backend": "wireguard-native" if s.encrypt else "vxlan", "tls-san": [a for a in [s.address, h.address] if a],
        })
        if s.disable:
            c["disable"] = s.disable
        if founder or first:
            c.update({"etcd-snapshot-schedule-cron": s.snapshots, "etcd-snapshot-retention": s.keep})
    # who joins checks the CA of the cluster before it says the token
    form = "{{.token}}\n"
    if first:
        # a server that joined another one keeps it, as long as it is there
        was = x.server_was if hosted.get(x.server_was, h.name) != h.name else ""
        c["server"] = was or "https://%s:6443" % seen[first.name].address
        form = "K10%s::%s:{{.token}}\n" % (ca, "server" if server else "node")
    elif founder:
        c["cluster-init"] = True
    c.update(s.config)
    write = lambda path, mode, **kw: file.content(h, path = path, mode = mode, _become = True, **kw).changed
    return any([
        write(ETC + "/token", "0600", secret_data = template.render(form, token = tokens["server" if server else "agent"])),
        server and write(ETC + "/agent-token", "0600", secret_data = template.render("{{.token}}\n", token = tokens["agent"])),
        write(ETC + "/config.yaml", "0600", data = "# Managed by sidera (sidera-module-library).\n" + json.indent(json.encode(c), indent = "  ") + "\n"),
        write(DEFINITIONS[p.init][0] % name, DEFINITIONS[p.init][1], data = template.render(
            src = "k3s/templates/service." + p.init, name = name, role = "server" if server else "agent",
            modules = ["br_netfilter", "overlay", "wireguard" if s.encrypt else "vxlan"],
        )),
    ])

def nodes(h):
    """Asks a server for the nodes of the cluster.

    Args:
      h (host): a server that runs.

    Returns:
      list[struct]: for each node: name; server; voter, whether it counts for the
        majority of etcd; ready; off, whether it takes no workloads; version; network,
        that of its pods.

    Fails:
      When the API does not answer.

    Example:
      log.info(", ".join([n.name for n in nodes(servers[0])]))
    """
    out = []
    for line in cmd.query(h, src = "k3s/scripts/nodes.sh", _become = True).out.stdout.splitlines():
        f = line.split(" ")
        out.append(struct(name = f[0], server = f[1] == "true", voter = f[2] == "True", ready = f[3] == "True", off = f[4] == "true", version = f[5].removeprefix("v"), network = f[6]))
    return out

def asked(servers):
    """Asks the servers for the nodes, one after another, until one answers.

    Args:
      servers (list[host]): the servers.

    Returns:
      tuple: the server that answered, and what nodes() returned.

    Fails:
      When none answers.

    Example:
      via, found = asked(servers)
    """
    for h in servers:
        r = attempt(nodes, h)
        if r.ok:
            return h, r.value
    fail("k3s: no server answers: %s" % ", ".join([h.name for h in servers]))

def steady(servers, name, gone = False):
    """Fails unless the cluster can do without a node for a while.

    Every other node has to be ready, and etcd, if there is one, has to keep its majority.

    Args:
      servers (list[host]): the servers.
      name (string): the node that will stop.
      gone (bool): whether the node leaves for good, so that etcd counts it no more.

    Returns:
      host: another server, one that answers.

    Fails:
      When a node is not ready, the majority would be lost, or no other server answers.

    Example:
      steady(servers, "k2")
    """
    others = [h for h in servers if h.name != name]
    if not others:
        fail("k3s: %s is the only server: without it there is no cluster" % name)
    # The cluster says that a node is ready for up to a minute after it stopped. So each
    # server speaks for itself.
    said = join([spawn(lambda h: attempt(nodes, h), h) for h in others])
    silent = [h.name for h, r in zip(others, said) if not r.ok]
    via, found = asked([h for h in others if h.name not in silent] or others)
    # a host that is no node, as one that was removed, is not missed
    down = [n.name for n in found if n.name != name and (not n.ready or n.name in silent)]
    if down:
        fail("k3s: not ready: %s: bring it back first, or take it out with remove.star" % ", ".join(down))
    voters = [n for n in found if n.voter and not (gone and n.name == name)]
    left = [n for n in voters if n.ready and n.name != name]
    # one server with SQLite has none, and can do without any agent
    if voters and len(left) * 2 <= len(voters):
        fail("k3s: without %s etcd has %d of %d members, and no majority" % (name, len(left), len(voters)))
    return via

def wait(via, name, version = ""):
    """Waits until a node is ready, for five minutes at most.

    Args:
      via (host): the server to ask; for a server, that one itself.
      name (string): the node.
      version (string): the version that it has to run; empty: any.

    Fails:
      When it is not ready in time.

    Example:
      wait(servers[0], "k3")
    """
    retry(lambda: _ready(via, name, version), attempts = 100, delay = "3s")

def _ready(via, name, version):
    """Fails unless a node is ready, with this version."""
    for n in nodes(via):
        if n.name == name:
            if n.ready and version in ["", n.version]:
                return
            fail("k3s: %s is not ready: it runs %s; journalctl -u 'k3s*' or /var/log/k3s*.log on it say more" % (name, n.version))
    fail("k3s: %s is not in the cluster; journalctl -u 'k3s*' or /var/log/k3s*.log on it say more" % name)

def _overlay(hosts, first):
    """Fails unless the nodes reach each other through the network of the pods.

    Its port is of UDP, which does not say when it is closed: only what travels
    through it does.
    """
    net = {n.name: n.network.split("/")[0] for n in nodes(first)}

    def tries(h):
        others = [net[t.name] for t in hosts if t.name != h.name]
        retry(lambda: cmd.query(h, src = "k3s/scripts/overlay.sh", args = others, _become = True, _timeout = "10m"), attempts = 10, delay = "3s")

    r = attempt(lambda: join([spawn(tries, h) for h in hosts]))
    if not r.ok:
        fail("k3s: the nodes are ready, and their pods do not reach each other. Port 8472/udp, or 51820/udp with encrypt, is closed between them, or k3s does not stay up on one: %s" % r.error.message)
