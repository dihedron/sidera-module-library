"""Looks after a cluster made by k3s.star.

status() tells how it is, and changes nothing. stop() takes a node out, and
rejoin() brings it back. upgrade() moves the cluster to a newer release, remove()
takes a node out for good, and uninstall() removes k3s from all the hosts, and
their data only if it is told to. The functions take the servers and the agents
as cluster() does.
"""

load("@op//cmd", "cmd")
load("@op//file", "file")
load("@op//pkg", "pkg")
load("@op//service", "service")
load("//k3s/k3s.star", "AT_ONCE", "DATA", "ETC", "FAMILIES", "PROGRAM", "asked", "full", "look", "nodes", "order", "program", "release", "steady", "unit", "wait")
load("//platform/platform.star", "platforms", "removed")
load("//redhat/redhat.star", "no_repository")

REQUIRES = requires(sidera = "[0.18.0,)")

TOOLS = tools(required = ["cp", "ip", "readlink", "sleep", "sort", "umount"], provides = provides(packages = ["k3s-selinux"], tools = [
    "ip6tables-legacy-restore", "ip6tables-legacy-save", "ip6tables-nft-restore", "ip6tables-nft-save",
    "iptables-legacy-restore", "iptables-legacy-save", "iptables-nft-restore", "iptables-nft-save", "k3s",
]))

def members(ctx):
    """Gives the servers and the agents that the parameters of a course name.

    Args:
      ctx (struct): what main() of the course got, with the parameters servers and
        agents.

    Returns:
      tuple: the servers, and the agents: none when there is no such group.

    Fails:
      When the run is limited to some hosts.

    Example:
      servers, agents = members(ctx)
    """
    if ctx.fleet.limit:
        # a part of the servers would pass for another cluster
        fail("k3s: the courses look at the whole cluster: leave out the limit")
    p = ctx.params
    servers = [h for h in ctx.fleet.select(p.servers)]
    # a cluster of servers alone needs no empty group in the fleet
    if not p.agents or (p.agents == "group:k3s-agent" and "k3s-agent" not in ctx.fleet.groups):
        return servers, []
    return servers, [h for h in ctx.fleet.select(p.agents)]

def hashed(given):
    """Reads hashes that a course got as a list.

    Args:
      given (list[string]): such as ["amd64=9b1f...", "arm64=07c2..."].

    Returns:
      map[string, string]: from the processor to the hash, as settings() takes them.

    Fails:
      When one is not KEY=SHA256.

    Example:
      hashed(ctx.params.hashes)
    """
    out = {}
    for g in given:
        key, _, value = g.partition("=")
        if key not in ["amd64", "arm64", "amd64-images", "arm64-images"] or not re.match(r"[0-9a-f]{64}$", value):
            fail("k3s: hash %r: want amd64=SHA256, arm64=SHA256, amd64-images=SHA256 or arm64-images=SHA256" % g)
        out[key] = value
    return out

def status(servers, agents):
    """Tells how the cluster is.

    Args:
      servers (list[host]): the servers, the stopped ones too.
      agents (list[host]): the agents.

    Returns:
      dict: "nodes", from the name of each to whether it is ready, its version and
        its role; "strangers", the nodes that are not among the hosts; "missing", the
        hosts that are no nodes; "etcd", the ready members and all; and by the name of
        each server that runs, "snapshots", the newest of its own, and "certificates",
        when the first of them ends. k3s renews them when it starts within 90 days of
        that.

    Fails:
      When no server answers.

    Example:
      print(json.indent(json.encode(status(servers, agents)), indent = "  "))
    """
    via, found = asked(servers)
    names = [h.name for h in servers + agents]
    voters = [n for n in found if n.voter]
    up = [h for h in servers if [n for n in found if n.name == h.name and n.ready]]
    return {
        "nodes": {n.name: "%s%s, %s, %s" % ("ready" if n.ready else "not ready", ", takes no workloads" if n.off else "", n.version, "server" if n.server else "agent") for n in found},
        "strangers": [n.name for n in found if n.name not in names],
        "missing": [n for n in names if n not in [f.name for f in found]],
        "etcd": "%d of %d members" % (len([n for n in voters if n.ready]), len(voters)) if voters else "none: SQLite",
        "snapshots": {h.name: cmd.query(h, src = "k3s/scripts/last.sh", _become = True).out.stdout.strip() or "none" for h in up},
        "certificates": {h.name: _end(h) for h in up},
    }

def _end(h):
    """When the first certificate of a server ends."""
    all = json.decode(cmd.query(h, src = "k3s/scripts/certificates.sh", _become = True).out.stdout)["Certificates"]
    # the CAs last ten years, and are not renewed
    return min([c["ExpiryTime"] for c in all if "CertSign" not in c["Usages"]])

def _place(servers, agents, name):
    """Finds a host by its name, and tells whether it is a server."""
    for h in servers + agents:
        if h.name == name:
            return h, h in servers
    fail("k3s: %s is not among the hosts: want one of %s" % (name, ", ".join([h.name for h in servers + agents])))

def _drained(via, name):
    """Moves the workloads of a node to others."""
    cmd.sh(via, src = "k3s/scripts/kubectl.sh", args = ["drain", name, "--ignore-daemonsets", "--delete-emptydir-data", "--timeout=5m"], _become = True, _timeout = "6m")

def _open(via, name):
    """Lets workloads onto a node again."""
    cmd.sh(via, src = "k3s/scripts/kubectl.sh", args = ["uncordon", name], _become = True)

def _silenced(h, server):
    """Stops k3s on a host and what it left running, and keeps it off at boot."""
    service.service(h, name = unit(server), state = "stopped", enabled = False, _become = True)
    cmd.ensure(h, src = "k3s/scripts/killall.sh", _become = True, _timeout = "3m")

def stop(servers, agents, name):
    """Takes a node out of the cluster, until rejoin().

    Its workloads move to other nodes first; what they kept in an emptyDir is lost, as
    with every move. Then k3s and all its containers stop, and do not start at boot. The
    node stays in the list of the cluster, as not ready.

    Args:
      servers (list[host]): the servers.
      agents (list[host]): the agents.
      name (string): the node to stop.

    Returns:
      dict: what status() gives.

    Fails:
      Before anything changes: when another node is not ready, etcd would lose its
      majority, or it is the only server. When a workload cannot move within five
      minutes: the node takes no new ones then, and goes on with those it has.

    Example:
      stop(servers, agents, "k2")
    """
    h, server = _place(servers, agents, name)
    via = steady(servers, name)
    _drained(via, name)
    _silenced(h, server)
    # the cluster takes up to a minute to notice, and what comes next should know
    retry(lambda: _noticed(via, name), attempts = 90, delay = "2s")
    return status(servers, agents)

def _noticed(via, name):
    """Fails while the cluster takes a node for ready that has stopped."""
    if [n for n in nodes(via) if n.name == name and n.ready]:
        fail("k3s: %s has stopped, and the cluster takes it for ready still" % name)

def rejoin(servers, agents, name):
    """Brings a node back that stop() took out.

    Args:
      servers (list[host]): the servers.
      agents (list[host]): the agents.
      name (string): the node.

    Returns:
      dict: what status() gives.

    Fails:
      When it is not ready within five minutes.

    Example:
      rejoin(servers, agents, "k2")
    """
    h, server = _place(servers, agents, name)
    service.service(h, name = unit(server), state = "started", enabled = True, _become = True)
    via, _ = asked([s for s in servers if s.name != name] or servers)
    wait(h if server else via, name)
    _open(via, name)
    return status(servers, agents)

def upgrade(servers, agents, version, hashes = {}, drain = False, at_once = 1):
    """Moves the cluster to a newer release, one node after another.

    First a snapshot of etcd is taken, or a copy of SQLite, next to it on the server.
    Then come the servers, and at last the agents. The containers go on while k3s
    restarts; a workload that talks to the API of a single server sees a gap. A run
    that broke off goes on where it was.

    Args:
      servers (list[host]): the servers.
      agents (list[host]): the agents.
      version (string): the release to have, at most one minor version ahead.
      hashes (map[string, string]): for a release that the module does not know, as in
        settings().
      drain (bool): move the workloads of each node away first.
      at_once (int): how many agents at a time.

    Returns:
      map[string, string]: by the name of the node, the version it runs.

    Fails:
      Before anything changes: when a node is not ready, runs a newer version or one
      that is too old, or the hash of the release is not known. Later, when a node does
      not come back within five minutes: those after it stay as they are.

    Example:
      upgrade(servers, agents, "1.37.4")
    """
    want = full(version)
    if at_once < 1 or at_once > AT_ONCE:
        fail("k3s: at_once %d: want 1 to %d" % (at_once, AT_ONCE))
    hosts = servers + agents
    ps = platforms(hosts, FAMILIES, "k3s")
    seen = look(hosts)
    via, found = asked(servers)
    runs = {n.name: n.version for n in found}
    missing = [h.name for h in hosts if h.name not in runs]
    if missing:
        fail("k3s: not in the cluster: %s" % ", ".join(missing))
    todo = [h for h in hosts if runs[h.name] != want]
    # the node at which a run broke off may be down: it has the new program
    down = [n.name for n in found if not n.ready and not (n.name in seen and seen[n.name].version == want and n.version != want)]
    if down:
        fail("k3s: not ready: %s: bring it back first, or take it out with remove.star" % ", ".join(down))
    for h in todo:
        allowed(h.name, runs[h.name], want)
    fetch = {h.name: release(ps[h.name], want, hashes, seen[h.name].images) for h in todo}
    if not todo:
        return runs
    etcd = [n for n in found if n.voter]
    if etcd and len(todo) == len(hosts):
        cmd.sh(via, script = "/usr/local/bin/k3s etcd-snapshot save --name \"$1\"", args = ["before-" + want.replace("+", "-")], _become = True, _timeout = "5m")

    def move(h):
        server = h in servers
        others = [s for s in servers if s.name != h.name]
        if server and others:
            steady(servers, h.name)
        helper = asked(others)[0] if others else h
        if drain:
            _drained(helper, h.name)
        if server and not etcd:
            service.service(h, name = "k3s", state = "stopped", _become = True)
            cmd.ensure(h, src = "k3s/scripts/copy.sh", args = [want], _become = True, _timeout = "10m")
        program(h, ps[h.name], seen[h.name].selinux, fetch[h.name])
        if service.restart(h, name = unit(server), _become = True, _timeout = "5m").skipped:
            return
        wait(h if server else helper, h.name, want)
        if drain:
            _open(helper, h.name)

    for h in todo:
        if h in servers:
            move(h)
    rest = [h for h in todo if h not in servers]
    for i in range(0, len(rest), at_once):
        join([spawn(move, h) for h in rest[i:i + at_once]])
    return {n.name: n.version for n in asked(servers)[1]}

def allowed(name, have, want):
    """Fails if a node cannot go from one version to another.

    Kubernetes goes up by one minor version at a time, and never down.

    Args:
      name (string): the node, for the error.
      have (string): the version it runs.
      want (string): the one asked for.

    Fails:
      When want is older, or more than one minor version ahead.

    Example:
      allowed("k1", "1.36.8+k3s1", "1.37.4+k3s1")
    """
    a, b = order(have), order(want)
    if b < a:
        fail("k3s: %s has %s, newer than %s: a downgrade is refused" % (name, have, want))
    if b[0] != a[0] or b[1] > a[1] + 1:
        fail("k3s: %s has %s: it goes up by one minor version at a time, so not to %s" % (name, have, want))

def remove(servers, agents, name, gone = False):
    """Takes a node out of the cluster for good.

    Its workloads move away, the cluster and etcd forget it, and k3s goes from the host
    with all its data: volumes of the node's own disk (local-path) are lost. Take it out
    of the fleet afterwards.

    Args:
      servers (list[host]): the servers.
      agents (list[host]): the agents.
      name (string): the node.
      gone (bool): the host is dead and will not come back: nothing is asked of it, and
        its workloads start elsewhere.

    Returns:
      dict: what status() gives of the others.

    Fails:
      Before anything changes: when another node is not ready, the servers that stay
      would have no majority, it is the only server, or the host is a node of another
      cluster.

    Example:
      remove(servers, agents, "k5")
    """
    h, server = _place(servers, agents, name)
    ps = {} if gone else platforms([h], FAMILIES, "k3s")
    via = steady(servers, name, gone = True)
    if not gone:
        # its data go: be sure that they are of this cluster, whatever the fleet says
        own, ours = [file.stat(x, path = DATA + "/agent/server-ca.crt", checksum = True, _become = True).out for x in [h, via]]
        if own.exists and own.sha256 != ours.sha256:
            fail("k3s: %s is a node of another cluster than %s: nothing was removed" % (name, via.name))
    if name in [n.name for n in nodes(via)]:
        if not gone:
            _drained(via, name)
            # A server that is told to leave etcd starts again and joins once more, as a
            # new member that nobody would miss until the majority is gone. Without its
            # token it cannot.
            file.absent(h, path = ETC + "/token", _become = True)
        # while it runs: two members of etcd cannot do without one, not even to forget it
        _forgotten(via, name)
    if not gone:
        _silenced(h, server)
        # it may have started again in between, and come back as a new node
        _forgotten(via, name)
        _wiped(h, ps[name], True)
    return status([s for s in servers if s.name != name], [a for a in agents if a.name != name])

def _forgotten(via, name):
    """Deletes a node from the cluster, and with it the member of etcd."""
    cmd.sh(via, src = "k3s/scripts/kubectl.sh", args = ["delete", "node", name, "--ignore-not-found", "--timeout=2m"], _become = True, _timeout = "3m")

def uninstall(servers, agents, name = "k3s", data = False, confirm = ""):
    """Removes k3s from the hosts, with all the containers.

    The data, the settings and the tokens stay, so that cluster() makes the same cluster
    of them again. With data they go too, for good, with the volumes on the nodes' own
    disks and the snapshots of etcd. The tokens in the project stay in any case.

    Args:
      servers (list[host]): the servers.
      agents (list[host]): the agents.
      name (string): the name of the cluster.
      data (bool): delete the data too.
      confirm (string): with data, the name of the cluster.

    Fails:
      Before anything changes: with data, when confirm is not the name of the cluster;
      when a host has a k3s that the module did not make, or is in another cluster.

    Example:
      uninstall(servers, agents)
    """
    if data and confirm != name:
        fail("k3s: this deletes the cluster %s with its volumes and snapshots for good: give confirm = %r" % (name, name))
    hosts = servers + agents
    ps = platforms(hosts, FAMILIES, "k3s")
    seen = look(hosts)
    wrong = [h.name for h in hosts if seen[h.name].foreign or seen[h.name].cluster not in ["", name]]
    if wrong:
        fail("k3s: not of the cluster %s: %s" % (name, ", ".join(wrong)))
    # the agents first, as they ask the servers
    for group in [agents, servers]:
        join([spawn(_wiped, h, ps[h.name], data) for h in group])

def _wiped(h, p, data):
    """Removes k3s from a host, and its data if it is told to."""
    for name in ["k3s", "k3s-agent"]:
        removed(h, p, name)
    cmd.ensure(h, src = "k3s/scripts/killall.sh", _become = True, _timeout = "3m")
    file.absent(h, path = PROGRAM, _become = True)
    if p.init == "openrc":
        for name in ["k3s", "k3s-agent"]:
            file.absent(h, path = "/var/log/%s.log" % name, _become = True)
    if not data:
        return
    for path in [DATA, ETC, "/etc/rancher/node", "/var/lib/kubelet", "/var/lib/cni", "/run/k3s", "/run/flannel"]:
        file.absent(h, path = path, recurse = True, _become = True)
    if p.family == "redhat":
        pkg.package(h, name = "k3s-selinux", state = "absent", _become = True, _timeout = "10m")
        no_repository(h, "rancher-k3s")

def kubeconfig(servers, dest, address = ""):
    """Copies the administrator's kubeconfig to a file of the project.

    It is full access to the cluster for whoever has the file, and it ends only when its
    certificate does, after a year. The file has mode 0600; keep it out of Git.

    Args:
      servers (list[host]): the servers.
      dest (string): the file, relative to the project, such as "secrets/k3s.yaml".
      address (string): how you reach the API: a name or address that is in its
        certificate; empty: that of the first server that answers.

    Returns:
      string: the file.

    Fails:
      When no server answers.

    Example:
      kubeconfig(servers, "secrets/k3s.yaml")
    """
    via, _ = asked(servers)
    copy = ETC + "/k3s-elsewhere.yaml"
    cmd.sh(via, src = "k3s/scripts/kubeconfig.sh", args = [address or via.address, copy], _become = True)
    r = attempt(lambda: file.fetch(via, path = copy, dest = dest, _become = True))
    file.absent(via, path = copy, _become = True)
    if not r.ok:
        fail("k3s: kubeconfig: %s" % r.error.message)
    return dest
