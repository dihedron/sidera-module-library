"""Makes an etcd cluster of one, three or five members, over mutual TLS.

etcd comes from its release archive, or from the package on FreeBSD, which etcd
releases nothing for. The hosts run Debian, a RHEL-like system, Alpine or
FreeBSD, in any mix.

  endpoints = cluster(hosts, settings())

The cluster makes its certificates, or takes those that settings() is given: as
their contents (keys as secrets), not as paths, since a module from Git reads the
files of its own repository, not those of the project that loads it.
"""

load("@op//cmd", "cmd")
load("@op//file", "file")
load("@op//http", "http")
load("@op//pkg", "pkg")
load("@op//service", "service")
load("@op//user", "user")
load("//certs/certs.star", "authority", "certificate", "same_authority")
load("//platform/platform.star", "daemon", "numbers", "places", "platforms", "running")

REQUIRES = requires(sidera = "[0.18.0,)")

TOOLS = tools(provides = provides(packages = ["coreos-etcd*", "tar"], tools = ["etcd", "etcdctl", "etcdutl", "tar"]))

# The families of systems that the module supports.
FAMILIES = ["alpine", "debian", "freebsd", "redhat"]
# Where etcd publishes a release; %s is its version.
RELEASES = "https://github.com/etcd-io/etcd/releases/download/v%s/"
# Where a member keeps the CA, its certificate and its key.
TLS = "/etc/etcd/tls"
# Where a member keeps its data, in a directory with the name of the cluster.
DATA = "/var/lib/etcd"
# Where a host keeps the archives it downloaded, so that it does so once.
CACHE = "/var/cache/etcd"
# The characters that the name of a cluster may have.
NAME = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_"

def settings(ca = "", certs = {}, keys = {}, version = "3.6.18", name = "etcd", heartbeat = 100, election = 1000, secrets = "secrets"):
    """Collects what a cluster needs, for cluster().

    Without a ca the cluster makes its own: the CA in the directory
    SECRETS/etcd-NAME of the project, and on each member a key that never leaves it.
    Whoever has a certificate of the CA can read and change everything in etcd: one
    that you give should be for its members and its clients only.

    Args:
      ca (string): the PEM of the CA that signed the certificates of the members and
        of the clients; empty: the cluster makes all three.
      certs (map[string, string]): by the name of the host, the PEM of each member's
        certificate: for its address and 127.0.0.1, as a server and as a client.
      keys (map[string, secret]): by the name of the host, the key of each.
      version (string): the release, checked against its published SHA256SUMS.
        FreeBSD hosts have the package of the same minor version, such as 3.6.
      name (string): the name of the cluster, of letters, digits, - and _. It keeps
        the cluster apart from others on the network, and names the directory of its
        data: with another name the cluster starts empty.
      heartbeat (int): how often the leader says that it is there, in milliseconds.
      election (int): how long the others wait for that before they choose another,
        in milliseconds. Raise both on a slow network.
      secrets (string): the directory of the project for what the cluster makes.

    Returns:
      struct: the settings, with a field for each argument.

    Fails:
      When name is not one that etcd takes, or certificates come without their CA.

    Example:
      s = settings(
          ca = read("ca.crt"),
          certs = {h.name: read(h.name + ".crt") for h in hosts},
          keys = {h.name: secret("file:pki/%s.key" % h.name) for h in hosts},
      )
    """
    # member: where an etcd that keeps its data in DATA itself has them
    if not name or name == "member" or [c for c in name.elems() if c not in NAME]:
        fail("etcd: name %r: want letters, digits, - and _, and not member" % name)
    if not ca and (certs or keys):
        fail("etcd: certificates or keys without the CA that signed them")
    return struct(ca = ca, certs = certs, keys = keys, version = version, name = name, heartbeat = heartbeat, election = election, secrets = secrets)

def own_authority(s):
    """Keeps the CA that a cluster makes for itself, for its members and its clients.

    A client, such as Patroni, gets its certificate of it with certificate() of the
    module certs.

    Args:
      s (struct): the settings; only secrets and name count.

    Returns:
      struct: what authority() of the module certs returns.

    Example:
      ca = own_authority(settings(name = "shop"))
    """
    return authority(s.secrets, "etcd-" + s.name)

def sha256_of(sums, name):
    """Finds the hash of a file in a listing of SHA256SUMS.

    Args:
      sums (string): the listing.
      name (string): the file.

    Returns:
      string: the hash.

    Fails:
      When the listing does not have the file.

    Example:
      sha256_of(sums, "etcd-v3.6.5-linux-amd64.tar.gz")
    """
    for line in sums.splitlines():
        f = line.split()
        if len(f) == 2 and f[1] == name:
            return f[0]
    fail("no published SHA-256 for %s" % name)

def endpoints_of(hosts):
    """Tells where clients reach the members.

    Args:
      hosts (list[host]): the members.

    Returns:
      list[string]: "ADDRESS:2379" for each.

    Example:
      etcd_endpoints = endpoints_of(hosts)
    """
    return [h.address + ":2379" for h in hosts]

def releases(hosts, ps, version):
    """Finds the release archive for the processor of each host.

    It asks GitHub, from the controller, for the list of hashes, and changes
    nothing.

    Args:
      hosts (list[host]): the hosts.
      ps (map[string, struct]): their platforms, from platforms().
      version (string): the release, such as "3.6.5".

    Returns:
      map[string, struct]: by the name of the host, the url, the file and the sha256
        of its archive; None for a FreeBSD host, which has a package.

    Fails:
      When there is no such release, or it has nothing for a processor.

    Example:
      archives = releases(hosts, platforms(hosts, FAMILIES, "etcd"), "3.6.5")
    """
    out = {h.name: None for h in hosts}
    hosts = [h for h in hosts if ps[h.name].family != "freebsd"]
    if not hosts:
        return out
    base = RELEASES % version
    sums = http.get(url = base + "SHA256SUMS").out.body
    for h in hosts:
        name = "etcd-v%s-%s-%s.tar.gz" % (version, ps[h.name].kernel, ps[h.name].arch)
        out[h.name] = struct(url = base + name, file = name, sha256 = sha256_of(sums, name))
    return out

def cluster(hosts, s):
    """Makes the cluster, or brings it to its settings.

    On a new cluster the members start together, as each waits for the majority. A
    later change, such as a new certificate or release, restarts one member after
    another, each once the cluster is whole again, so clients go on. A second run
    changes nothing.

    Members cannot be added or taken away: a cluster keeps the hosts it was made
    with.

    Args:
      hosts (list[host]): the members: 1, 3 or 5. A cluster of one stops with its
        host.
      s (struct): what settings() returned.

    Returns:
      list[string]: where clients reach the members, "ADDRESS:2379" for each.

    Fails:
      Before any host changes: for another number of hosts, a host without a
      certificate or a key when a CA is given, a member that trusts another CA than
      the one in the project, a system that is not supported, a release that is not
      there, or one that the etcd of a host cannot become (allowed()). Later: when the
      members do not form a cluster within two minutes; no other member is restarted
      then.

    Example:
      endpoints = cluster(hosts, settings(version = "3.6.5"))
    """
    if len(hosts) not in [1, 3, 5]:
        fail("etcd: %d hosts: a cluster has 1, 3 or 5" % len(hosts))
    for h in hosts:
        if s.ca and (h.name not in s.certs or h.name not in s.keys):
            fail("etcd: no certificate or key for %s" % h.name)
    ps = platforms(hosts, FAMILIES, "etcd")
    for h in hosts:
        allowed(h, ps[h.name], installed(h), s.version)
    archives = releases(hosts, ps, s.version)  # before any host changes
    own = None if s.ca else own_authority(s)
    if own:
        same_authority(hosts, TLS + "/ca.crt", own)
    # All the members at once: this installs and configures, and starts nothing.
    changed = join([spawn(member, s, hosts, h, ps[h.name], archives[h.name], own) for h in hosts])
    if not installed(hosts[0]):
        # only in a simulation, which installs nothing: there is no cluster to wait for
        log.info("etcd: a new cluster: the rest needs the programs, which a simulation does not install")
        return endpoints_of(hosts)

    # the members start together: each waits for the quorum
    started = join([spawn(lambda h: running(h, ps[h.name], "etcd"), h) for h in hosts])
    retry(lambda: healthy(hosts), attempts = 60, delay = "2s")
    # One that ran before still has the old settings. One member at a time: the others
    # keep the majority.
    for h, c, new in zip(hosts, changed, started):
        if c and not new:
            service.restart(h, name = "etcd", _become = True)
            retry(lambda: healthy(hosts), attempts = 60, delay = "2s")
    return endpoints_of(hosts)

def installed(h):
    """Tells which version of etcd a host has, whether it runs or not.

    Args:
      h (host): the host.

    Returns:
      string: the version, such as "3.6.5"; empty without etcd.

    Example:
      log.info(installed(h) or "none")
    """
    return cmd.query(h, src = "etcd/scripts/installed.sh").out.stdout.strip()

def allowed(h, p, have, want):
    """Fails if etcd cannot go from one version to another.

    etcd goes up by one minor version at a time, and its data may not open with an
    older one.

    Args:
      h (host): the host, for the error.
      p (struct): its platform. FreeBSD's package chooses the last number, which
        therefore does not count there.
      have (string): the version of the host; empty if it has none.
      want (string): the one asked for.

    Fails:
      When want is older, or more than one minor version ahead.

    Example:
      allowed(h, ps[h.name], installed(h), "3.6.18")
    """
    if not have:
        return
    a, b = numbers(have), numbers(want)
    if len(b) != 3:
        fail("etcd: version %r: want three numbers, such as 3.6.18" % want)
    if p.family == "freebsd":
        a, b = a[:2], b[:2]
    if b < a:
        fail("etcd: %s has %s, newer than %s: a downgrade is refused" % (h.name, have, want))
    if b[0] != a[0] or b[1] > a[1] + 1:
        fail("etcd: %s has %s: it goes up by one minor version at a time, so not to %s" % (h.name, have, want))

def software(h, version, archive):
    """Installs the programs of etcd on a host, from the archive or the package.

    Args:
      h (host): the host.
      version (string): the release.
      archive (optional[struct]): its archive, from releases(); None for the package
        of FreeBSD, which has the newest release of the same minor version.

    Returns:
      bool: whether the programs changed.

    Example:
      changed = software(h, "3.6.18", archives[h.name])
    """
    if archive == None:
        # its programs are where the links of release() are on Linux
        return pkg.package(h, name = "coreos-etcd" + "".join(version.split(".")[:2]), update_cache = True, _become = True).changed
    return release(h, version, archive)

def member(s, hosts, h, p, archive, own = None):
    """Installs etcd on one member, with its certificates and its service.

    It starts nothing: cluster() does, when all the members are ready.

    Args:
      s (struct): what settings() returned.
      hosts (list[host]): all the members, which each one has to know.
      h (host): this one.
      p (struct): its platform, from platforms().
      archive (optional[struct]): its archive, from releases(); None for the package.
      own (optional[struct]): the CA that the cluster made, from own_authority();
        None when the certificates are given.

    Returns:
      bool: whether something changed that only a restart brings in.

    Example:
      changed = member(s, hosts, h, ps[h.name], archives[h.name])
    """
    programs = software(h, s.version, archive)
    # The user that etcd runs as, and its directories. The user reads its key and
    # cannot change it, and nobody else reads the data.
    places(h, p, ["/var/lib"])
    user.group(h, name = "etcd", system = True, _become = True)
    user.user(h, name = "etcd", group = "etcd", system = True, home = DATA, shell = p.nologin, create_home = False, _become = True)
    file.directory(h, path = "/etc/etcd", mode = "0755", _become = True)
    file.directory(h, path = TLS, owner = "root", group = "etcd", mode = "0750", _become = True)
    file.directory(h, path = DATA, owner = "etcd", group = "etcd", mode = "0700", _become = True)
    peer, client = "https://%s:2380" % h.address, "https://%s:2379" % h.address
    cert = ["cert-file=%s/server.crt" % TLS, "key-file=%s/server.key" % TLS, "trusted-ca-file=%s/ca.crt" % TLS, "client-cert-auth"]
    # The certificates and the service. Any of them that changes asks for a restart.
    # A key that the host makes comes with a new certificate.
    if own:
        pem = certificate(h, own, TLS + "/server.key", "root", "etcd", "0640", [h.address, "127.0.0.1"])
    else:
        pem = s.certs[h.name]
    return any([
        programs,
        file.content(h, path = TLS + "/ca.crt", data = own.pem if own else s.ca, mode = "0644", _become = True).changed,
        file.content(h, path = TLS + "/server.crt", data = pem, mode = "0644", _become = True).changed,
        not own and file.content(h, path = TLS + "/server.key", secret_data = s.keys[h.name], mode = "0640", group = "etcd", _become = True).changed,
        daemon(h, p, "etcd", description = "etcd", command = "/usr/local/bin/etcd", user = "etcd", notify = True, nofile = 65536, args = [
            "--name=" + h.name, "--data-dir=%s/%s" % (DATA, s.name),
            "--listen-peer-urls=" + peer, "--initial-advertise-peer-urls=" + peer,
            "--listen-client-urls=%s,https://127.0.0.1:2379" % client, "--advertise-client-urls=" + client,
            "--initial-cluster=" + ",".join(["%s=https://%s:2380" % (m.name, m.address) for m in hosts]),
            "--initial-cluster-state=new", "--initial-cluster-token=" + s.name,
            "--heartbeat-interval=%d" % s.heartbeat, "--election-timeout=%d" % s.election,
        ] + ["--" + a for a in cert] + ["--peer-" + a for a in cert]),
    ])

def release(h, version, archive):
    """Installs the programs of a release on a Linux host.

    Each release has a directory of its own in /opt, and links in /usr/local/bin
    point to the one in use, so another release changes the links only. Those that
    were there before stay in /opt.

    Args:
      h (host): the host.
      version (string): the release.
      archive (struct): its archive for this host, from releases().

    Returns:
      bool: whether the programs in use changed.

    Fails:
      When the archive does not have the hash that etcd published.

    Example:
      changed = release(h, "3.6.5", archives[h.name])
    """
    # Some small images have no tar.
    pkg.package(h, name = "tar", update_cache = True, _become = True)
    opt = "/opt/etcd-v" + version
    file.directory(h, path = CACHE, mode = "0755", _become = True)
    file.download(h, url = archive.url, sha256 = archive.sha256, dest = CACHE + "/" + archive.file, mode = "0644", _become = True)
    file.unpack(h, host_src = CACHE + "/" + archive.file, dest = opt, creates = opt + "/etcd", strip = 1, _become = True)
    return any([file.link(h, path = "/usr/local/bin/" + t, target = opt + "/" + t, force = True, _become = True).changed for t in ["etcd", "etcdctl", "etcdutl"]])

def etcdctl(hosts, h, args):
    """Runs etcdctl on a member, to look at the cluster.

    It runs as the user etcd, with the certificate of the member. The arguments must
    be ones that only read: sidera runs it in a simulation too.

    Args:
      hosts (list[host]): the members to ask.
      h (host): the member to run it on.
      args (list[string]): its arguments, such as ["member", "list"].

    Returns:
      string: what it prints.

    Fails:
      When one of the members does not answer.

    Example:
      log.info(etcdctl(hosts, hosts[0], ["endpoint", "status", "-w", "table"]))
    """
    return cmd.query(h, src = "etcd/scripts/etcdctl.sh", args = [",".join(endpoints_of(hosts)), TLS] + args, _become = "etcd").out.stdout

def healthy(hosts):
    """Fails unless every member answers, and the cluster has its majority.

    Use it with retry(), to wait for the cluster.

    Args:
      hosts (list[host]): the members. The first one runs the check.

    Fails:
      When a member does not answer.

    Example:
      retry(lambda: healthy(hosts), attempts = 60, delay = "2s")
    """
    etcdctl(hosts, hosts[0], ["endpoint", "health"])

def leader(hosts, h = None):
    """Finds the member that leads.

    Args:
      hosts (list[host]): the members.
      h (optional[host]): the member to ask; the first one if it is left out. Give
        one that runs.

    Returns:
      string: the name of the member.

    Fails:
      When h does not answer, or there is no leader.

    Example:
      log.info("the leader is " + leader(hosts))
    """
    # a member that is down makes etcdctl fail: ask h alone
    h = h or hosts[0]
    st = json.decode(etcdctl([h], h, ["endpoint", "status", "-w", "json"]))[0]["Status"]
    for m in json.decode(etcdctl([h], h, ["member", "list", "-w", "json"]))["members"]:
        if m["ID"] == st["leader"]:
            return m["name"]
    fail("etcd: no leader")
