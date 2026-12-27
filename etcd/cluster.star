"""An etcd cluster over mutual TLS, from etcd's release archive, or from the
package on FreeBSD, which etcd releases nothing for. Debian, RHEL-like, Alpine
and FreeBSD hosts, in any mix; one, three or five members.

    endpoints = cluster(hosts, settings(...))

Certificates and keys are given as their contents (keys as secrets), not as
paths: a module from Git reads the files of its own repository, not those of
the project that loads it.
"""

load("@op//cmd", "cmd")
load("@op//file", "file")
load("@op//http", "http")
load("@op//pkg", "pkg")
load("@op//service", "service")
load("@op//user", "user")
load("//platform/platform.star", "daemon", "places", "platforms", "running")

REQUIRES = requires(sidera = "[0.13.0,)")

TOOLS = tools(provides = provides(packages = ["coreos-etcd*", "tar"], tools = ["etcd", "etcdctl", "etcdutl", "tar"]))

FAMILIES = ["alpine", "debian", "freebsd", "redhat"]
RELEASES = "https://github.com/etcd-io/etcd/releases/download/v%s/"
TLS = "/etc/etcd/tls"
DATA = "/var/lib/etcd"
CACHE = "/var/cache/etcd"
NAME = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_"

def settings(ca, certs, keys, version = "3.6.5", name = "etcd", heartbeat = 100, election = 1000):
    """What a cluster needs.

    ca: the PEM of the CA that signed the certificates of the members and of
      the clients. Whoever has a certificate of it can read and change
      everything: give etcd a CA of its own.
    certs, keys: by host name, the PEM of each member's certificate (for its
      address and 127.0.0.1, as a server and as a client) and its key, a
      secret.
    version: etcd's release, checked against its published SHA256SUMS. FreeBSD
      hosts have the package of the same minor version, such as 3.6.
    name: the cluster's, which keeps it apart from others on the network.
    heartbeat, election: etcd's intervals, in milliseconds.
    """
    # member: where an etcd that keeps its data in DATA itself has them
    if not name or name == "member" or [c for c in name.elems() if c not in NAME]:
        fail("etcd: name %r: want letters, digits, - and _, and not member" % name)
    return struct(ca = ca, certs = certs, keys = keys, version = version, name = name, heartbeat = heartbeat, election = election)

def sha256_of(sums, name):
    """The hash of the file name in a SHA256SUMS listing; fails without one."""
    for line in sums.splitlines():
        f = line.split()
        if len(f) == 2 and f[1] == name:
            return f[0]
    fail("no published SHA-256 for %s" % name)

def endpoints_of(hosts):
    """Where clients reach the members: HOST:PORT for each."""
    return [h.address + ":2379" for h in hosts]

def releases(hosts, ps, version):
    """By host name, the release archive for its processor: url, file, sha256;
    None for a FreeBSD host, which has a package."""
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
    """Installs and starts the cluster; returns its endpoints, HOST:PORT.

    A change restarts one member after another, each once the cluster is whole
    again. The members of a cluster cannot be added or removed."""
    if len(hosts) not in [1, 3, 5]:
        fail("etcd: %d hosts: a cluster has 1, 3 or 5" % len(hosts))
    for h in hosts:
        if h.name not in s.certs or h.name not in s.keys:
            fail("etcd: no certificate or key for %s" % h.name)
    ps = platforms(hosts, FAMILIES, "etcd")
    archives = releases(hosts, ps, s.version)  # before any host changes
    changed = join([spawn(member, s, hosts, h, ps[h.name], archives[h.name]) for h in hosts])

    # the members start together: each waits for the quorum
    started = join([spawn(lambda h: running(h, ps[h.name], "etcd"), h) for h in hosts])
    retry(lambda: healthy(hosts), attempts = 60, delay = "2s")
    for h, c, new in zip(hosts, changed, started):
        if c and not new:
            service.restart(h, name = "etcd", _become = True)
            retry(lambda: healthy(hosts), attempts = 60, delay = "2s")
    return endpoints_of(hosts)

def member(s, hosts, h, p, archive):
    """etcd, the certificates and the service of one member; returns whether
    something changed that a restart must bring in."""
    if archive == None:
        # its programs are where the links below are on Linux
        software = pkg.package(h, name = "coreos-etcd" + "".join(s.version.split(".")[:2]), update_cache = True, _become = True).changed
    else:
        software = release(h, s.version, archive)
    places(h, p, ["/var/lib"])
    user.group(h, name = "etcd", system = True, _become = True)
    user.user(h, name = "etcd", group = "etcd", system = True, home = DATA, shell = p.nologin, create_home = False, _become = True)
    file.directory(h, path = "/etc/etcd", mode = "0755", _become = True)
    file.directory(h, path = TLS, owner = "root", group = "etcd", mode = "0750", _become = True)
    file.directory(h, path = DATA, owner = "etcd", group = "etcd", mode = "0700", _become = True)
    peer, client = "https://%s:2380" % h.address, "https://%s:2379" % h.address
    cert = ["cert-file=%s/server.crt" % TLS, "key-file=%s/server.key" % TLS, "trusted-ca-file=%s/ca.crt" % TLS, "client-cert-auth"]
    return any([
        software,
        file.content(h, path = TLS + "/ca.crt", data = s.ca, mode = "0644", _become = True).changed,
        file.content(h, path = TLS + "/server.crt", data = s.certs[h.name], mode = "0644", _become = True).changed,
        file.content(h, path = TLS + "/server.key", secret_data = s.keys[h.name], mode = "0640", group = "etcd", _become = True).changed,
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
    """The programs of etcd's release on a Linux host; returns whether they
    changed."""
    pkg.package(h, name = "tar", update_cache = True, _become = True)
    opt = "/opt/etcd-v" + version
    file.directory(h, path = CACHE, mode = "0755", _become = True)
    file.download(h, url = archive.url, sha256 = archive.sha256, dest = CACHE + "/" + archive.file, mode = "0644", _become = True)
    file.unpack(h, host_src = CACHE + "/" + archive.file, dest = opt, creates = opt + "/etcd", strip = 1, _become = True)
    return any([file.link(h, path = "/usr/local/bin/" + t, target = opt + "/" + t, force = True, _become = True).changed for t in ["etcd", "etcdctl", "etcdutl"]])

def etcdctl(hosts, h, args):
    """What etcdctl prints on the member h, with the hosts as its endpoints
    and h's own certificate."""
    return cmd.query(h, src = "etcd/scripts/etcdctl.sh", args = [",".join(endpoints_of(hosts)), TLS] + args, _become = "etcd").out.stdout

def healthy(hosts):
    """Fails unless every member answers, and the quorum with it."""
    etcdctl(hosts, hosts[0], ["endpoint", "health"])

def leader(hosts, h = None):
    """The name of the member that leads, as h (the first host) sees it."""
    # a member that is down makes etcdctl fail: ask h alone
    h = h or hosts[0]
    st = json.decode(etcdctl([h], h, ["endpoint", "status", "-w", "json"]))[0]["Status"]
    for m in json.decode(etcdctl([h], h, ["member", "list", "-w", "json"]))["members"]:
        if m["ID"] == st["leader"]:
            return m["name"]
    fail("etcd: no leader")
