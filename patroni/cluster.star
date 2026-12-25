"""A Patroni cluster: PostgreSQL from PGDG, Patroni, and an etcd member on
each host, over TLS. Debian and Ubuntu hosts; three or five members.

    cluster(hosts, settings(...))

The first host bootstraps the cluster. Certificates and keys are given as
their contents (keys as secrets), not as paths: a module from Git reads the
files of its own repository, not those of the project that loads it.
"""

load("@op//cmd", "cmd")
load("@op//file", "file")
load("@op//http", "http")
load("@op//local", "local")
load("@op//pkg", "pkg")
load("@op//service", "service")

TOOLS = tools(
    required = ["gpg"],
    provides = provides(packages = ["postgresql-common", "postgresql-*", "patroni", "python3-psycopg2"], tools = ["etcd", "etcdctl", "patronictl"]),
)

# the key that signs PGDG's packages, by its fingerprint
PGDG_KEY = "https://www.postgresql.org/media/keys/ACCC4CF8.asc"
PGDG_FINGERPRINT = "B97B0AFCAA1A47F044F244A07FCC7D46ACCC4CF8"

TLS = "/etc/patroni/tls"

def settings(
        ca,
        certs,
        keys,
        postgres_password,
        replicator_password,
        scope = "pg",
        pg_major = "17",
        patroni_version = "",
        etcd_version = "3.6.5",
        pgdg_fingerprint = PGDG_FINGERPRINT,
        clients = [],
        priorities = {},
        max_connections = 200,
        ttl = 30,
        loop_wait = 10,
        retry_timeout = 10,
        etcd_heartbeat = 100,
        etcd_election = 1000):
    """What a cluster needs.

    ca: the PEM of the CA that signed the members' certificates.
    certs, keys: by host name, the PEM of each member's certificate (for its
      address and 127.0.0.1) and its key, a secret.
    postgres_password, replicator_password: secrets.
    clients: CIDRs that may connect to the databases, besides the members.
    priorities: by host name, Patroni's failover_priority (default 1; 0 never
      becomes the leader).
    """
    return struct(
        ca = ca, certs = certs, keys = keys,
        postgres_password = postgres_password, replicator_password = replicator_password,
        scope = scope, pg_major = pg_major, patroni_version = patroni_version,
        etcd_version = etcd_version, pgdg_fingerprint = pgdg_fingerprint,
        clients = clients, priorities = priorities, max_connections = max_connections,
        ttl = ttl, loop_wait = loop_wait, retry_timeout = retry_timeout,
        etcd_heartbeat = etcd_heartbeat, etcd_election = etcd_election,
    )

def sha256_of(sums, file):
    """The hash of file in a SHA256SUMS listing; fails without one."""
    for line in sums.splitlines():
        f = line.split()
        if len(f) == 2 and f[1] == file:
            return f[0]
    fail("no published SHA-256 for %s" % file)

def cluster(hosts, s):
    """Installs and starts the cluster; returns the name of its leader."""
    if len(hosts) not in [3, 5]:
        fail("patroni: %d hosts: a cluster has 3 or 5" % len(hosts))
    for h in hosts:
        if h.name not in s.certs or h.name not in s.keys:
            fail("patroni: no certificate or key for %s" % h.name)
    base = "https://github.com/etcd-io/etcd/releases/download/v%s" % s.etcd_version
    tarball = "etcd-v%s-linux-amd64.tar.gz" % s.etcd_version
    etcd = {"url": base + "/" + tarball, "sha256": sha256_of(http.get(url = base + "/SHA256SUMS").out.body, tarball), "file": tarball}
    key = http.get(url = PGDG_KEY).out.body
    join([spawn(member, s, hosts, h, key, etcd) for h in hosts])

    # the etcd members start together: each waits for the quorum
    join([spawn(lambda h: service.service(h, name = "patroni-etcd", state = "started", _become = True), h) for h in hosts])
    first = hosts[0]
    retry(lambda: etcdctl(hosts, first, ["endpoint", "health", "--cluster"]), attempts = 60, delay = "2s")

    service.service(first, name = "patroni", state = "started", _become = True)
    retry(lambda: leader(s, first), attempts = 90, delay = "2s")
    join([spawn(lambda h: service.service(h, name = "patroni", state = "started", _become = True), h) for h in hosts])
    return retry(lambda: ready(s, first, len(hosts)), attempts = 80, delay = "3s")

def member(s, hosts, h, key, etcd):
    """The packages, etcd, the certificates, the units and the configuration of one member."""
    name = h.name

    # the PGDG key, checked against its pinned fingerprint before apt trusts it
    file.content(h, path = "/etc/apt/keyrings/pgdg.asc", data = key, mode = "0644", _become = True)
    fpr = cmd.query(h, script = "gpg --show-keys --with-colons /etc/apt/keyrings/pgdg.asc | awk -F: '$1 == \"fpr\" {print $10; exit}'").out.stdout.strip()
    if fpr != s.pgdg_fingerprint:
        fail("%s: the PGDG signing key is %s, not the pinned %s" % (name, fpr, s.pgdg_fingerprint))
    codename = cmd.query(h, script = """awk -F= '$1 == "VERSION_CODENAME" { gsub(/"/, "", $2); print $2 }' /etc/os-release""").out.stdout.strip()
    file.content(h, path = "/etc/apt/sources.list.d/pgdg.sources", mode = "0644", _become = True,
        data = template.render(local.read(src = "patroni/templates/pgdg.sources").out.content, codename = codename))
    # the server package makes a cluster, main, and starts it on 5432, unless
    # postgresql-common says not to: Patroni makes its own
    pkg.package(h, name = "postgresql-common", update_cache = True, _become = True)
    file.line(h, path = "/etc/postgresql-common/createcluster.conf", line = "create_main_cluster = false",
              match = "^#?\\s*create_main_cluster", _become = True)
    pkg.package(h, name = "postgresql-" + s.pg_major, _become = True)
    pkg.package(h, name = "patroni", version = s.patroni_version, _become = True)
    pkg.package(h, name = "python3-psycopg2", _become = True)
    # a cluster made before stays on disk, never started. The unit patroni is
    # the module's own, which takes the place of the package's (below)
    service.service(h, name = "postgresql", state = "stopped", enabled = False, _become = True)

    # etcd, upstream, checked against the release's SHA256SUMS
    opt = "/opt/etcd-v" + s.etcd_version
    file.download(h, url = etcd["url"], sha256 = etcd["sha256"], dest = "/root/" + etcd["file"], mode = "0600", _become = True)
    file.unpack(h, host_src = "/root/" + etcd["file"], dest = opt, creates = opt + "/etcd", strip = 1, _become = True)
    for tool in ["etcd", "etcdctl", "etcdutl"]:
        file.link(h, path = "/usr/local/bin/" + tool, target = opt + "/" + tool, force = True, _become = True)

    for d in ["/etc/patroni", TLS, "/var/lib/etcd"]:
        file.directory(h, path = d, _become = True)
    file.directory(h, path = "/var/lib/postgresql/" + s.pg_major, _become = "postgres")
    file.content(h, path = TLS + "/ca.crt", data = s.ca, mode = "0644", _become = True)
    file.content(h, path = TLS + "/server.crt", data = s.certs[name], mode = "0644", owner = "postgres", group = "postgres", _become = True)
    file.content(h, path = TLS + "/server.key", secret_data = s.keys[name], mode = "0600", owner = "postgres", group = "postgres", _become = True)

    file.content(h, path = "/etc/systemd/system/patroni-etcd.service", mode = "0644", _become = True,
        data = template.render(local.read(src = "patroni/templates/etcd.service").out.content,
            name = name, ip = h.address, scope = s.scope, heartbeat = s.etcd_heartbeat, election = s.etcd_election,
            cluster = ",".join(["%s=http://%s:2380" % (m.name, m.address) for m in hosts])))
    file.content(h, path = "/etc/systemd/system/patroni.service", mode = "0644", _become = True,
        data = template.render(local.read(src = "patroni/templates/patroni.service").out.content, scope = s.scope))
    file.content(h, path = "/etc/patroni/%s.yml" % s.scope, mode = "0600", owner = "postgres", group = "postgres", _become = True,
        secret_data = template.render(local.read(src = "patroni/templates/patroni.yml").out.content,
            scope = s.scope, name = name, ip = h.address, pg_major = s.pg_major,
            etcd_hosts = ",".join(["%s:2379" % m.address for m in hosts]),
            peers = [m.address for m in hosts], clients = s.clients, max_connections = s.max_connections,
            ttl = s.ttl, loop_wait = s.loop_wait, retry_timeout = s.retry_timeout,
            priority = s.priorities.get(name, 1),
            postgres = s.postgres_password, replicator = s.replicator_password))
    service.service(h, name = "patroni-etcd", enabled = True, daemon_reload = True, _become = True)
    service.service(h, name = "patroni", enabled = True, daemon_reload = True, _become = True)

def etcdctl(hosts, h, args):
    endpoints = ",".join(["%s:2379" % m.address for m in hosts])
    return cmd.query(h, script = 'e=$1; shift; /usr/local/bin/etcdctl --endpoints "$e" "$@"', args = [endpoints] + args, _become = True)

def members(s, h):
    """The members as patronictl lists them."""
    out = cmd.query(h, script = 'patronictl -c "$1" list -f json', args = ["/etc/patroni/%s.yml" % s.scope], _become = "postgres").out.stdout
    return json.decode(out or "[]")

def leader(s, h):
    """The leader's name; fails when there is none."""
    for m in members(s, h):
        if m["Role"] == "Leader":
            return m["Member"]
    fail("patroni: no leader yet")

def ready(s, h, n):
    """The leader's name, once it runs and the n - 1 others stream as quorum
    standbys; fails otherwise."""
    ms = members(s, h)
    leaders = [m for m in ms if m["Role"] == "Leader" and m["State"] == "running"]
    standbys = [m for m in ms if m["Role"] == "Quorum Standby" and m["State"] == "streaming"]
    if len(leaders) != 1 or len(standbys) != n - 1:
        fail("patroni: not ready: %s" % ", ".join(["%s %s %s" % (m["Member"], m["Role"], m["State"]) for m in ms]))
    return leaders[0]["Member"]
