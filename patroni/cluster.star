"""A Patroni cluster: PostgreSQL from PGDG, Patroni, and an etcd member on
each host, over TLS. Debian, Ubuntu and RHEL-like hosts, in any mix; three or
five members. Not Alpine: PGDG has no packages for it.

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
load("//lib/platform.star", "platforms", "running")

REQUIRES = requires(sidera = "[0.13.0,)")

TOOLS = tools(
    required = ["gpg"],
    optional = ["psql"],
    provides = provides(packages = ["postgresql*", "patroni", "patroni-etcd", "python3-psycopg2", "tar"], tools = ["etcd", "etcdctl", "patronictl", "tar"]),
)

# the key that signs PGDG's packages, by its fingerprint
PGDG_KEY = "https://www.postgresql.org/media/keys/ACCC4CF8.asc"
PGDG_FINGERPRINT = "B97B0AFCAA1A47F044F244A07FCC7D46ACCC4CF8"

# the yum repositories' keys, one for each processor: file, fingerprint
PGDG_YUM = "https://download.postgresql.org/pub/repos/yum/keys/"
PGDG_YUM_KEYS = {
    "amd64": ("PGDG-RPM-GPG-KEY-RHEL", "D4BF08AE67A0B4C7A1DBCCD240BCA2B408B40D20"),
    "arm64": ("PGDG-RPM-GPG-KEY-AARCH64-RHEL", "B031F89FC983E98262906B6E177B343BB9738825"),
}

# where each family keeps PostgreSQL: %s is the major version. service is the
# package's own, which stays off
LAYOUTS = {
    "debian": struct(bin = "/usr/lib/postgresql/%s/bin", data = "/var/lib/postgresql/%s", service = "postgresql"),
    "redhat": struct(bin = "/usr/pgsql-%s/bin", data = "/var/lib/pgsql/%s", service = "postgresql-%s"),
}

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
        pgdg_yum_fingerprint = "",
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
    pgdg_fingerprint, pgdg_yum_fingerprint: of the keys that sign PGDG's apt
      and yum repositories (empty: the pinned ones of PGDG_YUM_KEYS).
    clients: CIDRs that may connect to the databases, besides the members.
    priorities: by host name, Patroni's failover_priority (default 1; 0 never
      becomes the leader).
    """
    return struct(
        ca = ca, certs = certs, keys = keys,
        postgres_password = postgres_password, replicator_password = replicator_password,
        scope = scope, pg_major = pg_major, patroni_version = patroni_version,
        etcd_version = etcd_version, pgdg_fingerprint = pgdg_fingerprint,
        pgdg_yum_fingerprint = pgdg_yum_fingerprint, clients = clients, priorities = priorities, max_connections = max_connections,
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
    ps = platforms(hosts, sorted(LAYOUTS), "patroni")
    same_sorting(hosts, ps, s)
    base = "https://github.com/etcd-io/etcd/releases/download/v%s/" % s.etcd_version
    sums = http.get(url = base + "SHA256SUMS").out.body
    # every hash is known before any host changes
    etcd, keys = {}, {}
    for h in hosts:
        p = ps[h.name]
        tarball = "etcd-v%s-%s-%s.tar.gz" % (s.etcd_version, p.kernel, p.arch)
        etcd[h.name] = {"url": base + tarball, "sha256": sha256_of(sums, tarball), "file": tarball}
        url = PGDG_KEY if p.family == "debian" else PGDG_YUM + PGDG_YUM_KEYS[p.arch][0]
        if url not in keys:
            keys[url] = http.get(url = url).out.body
        etcd[h.name]["key"] = keys[url]
    join([spawn(member, s, hosts, h, ps[h.name], etcd[h.name]) for h in hosts])

    # the etcd members start together: each waits for the quorum
    join([spawn(lambda h: running(h, ps[h.name], "patroni-etcd"), h) for h in hosts])
    first = hosts[0]
    retry(lambda: etcdctl(hosts, first, ["endpoint", "health", "--cluster"]), attempts = 60, delay = "2s")

    running(first, ps[first.name], "patroni")
    retry(lambda: leader(s, first), attempts = 90, delay = "2s")
    join([spawn(lambda h: running(h, ps[h.name], "patroni"), h) for h in hosts])
    return retry(lambda: ready(s, first, len(hosts)), attempts = 80, delay = "3s")

def sorting(pg_major):
    """initdb's options for the order of text. Replicas copy indexes byte for
    byte, so every member must sort alike, and C libraries do not: the order
    is PostgreSQL's own, or that of the bytes before version 17."""
    return ["locale: C"] + (["locale-provider: builtin", "builtin-locale: C.UTF-8"] if int(pg_major) >= 17 else [])

def same_sorting(hosts, ps, s):
    """Fails if the hosts run different systems and a cluster made before has
    a database whose order of text depends on the system."""
    # a minor release of a RHEL-like system keeps its C library
    if len({(p.os_id, p.version.split(".")[0] if p.family == "redhat" else p.version): True for p in ps.values()}) == 1:
        return
    data = lambda h: LAYOUTS[ps[h.name].family].data % s.pg_major + "/" + s.scope
    made = [h for h in hosts if file.stat(h, path = data(h) + "/PG_VERSION", _become = True).out.exists]
    # psql's code 2: the server of this member is down
    answers = [(h, cmd.query(h, src = "patroni/scripts/sorting.sh", ok_codes = [0, 2], _become = "postgres").out) for h in made]
    if made and all([a.exit_code == 2 for _, a in answers]):
        fail("patroni: the cluster %s exists, and PostgreSQL runs on none of its members: start it, so that the order of its databases' text can be checked" % s.scope)
    for h, a in answers:
        unsafe = a.stdout.split()
        if unsafe:
            fail("patroni: %s: the order of text of the databases %s comes from the system, and the hosts run different ones: indexes would break. Keep the cluster on one system and version, or make a new cluster and load a dump into it" % (h.name, ", ".join(unsafe)))

def trusted_key(h, path, key, want):
    """Writes a repository's signing key, checked against its pinned
    fingerprint before the package manager trusts it."""
    file.content(h, path = path, data = key, mode = "0644", _become = True)
    fpr = cmd.query(h, script = "gpg --show-keys --with-colons \"$1\" | awk -F: '$1 == \"fpr\" {print $10; exit}'", args = [path]).out.stdout.strip()
    if fpr != want:
        fail("%s: the PGDG signing key is %s, not the pinned %s" % (h.name, fpr, want))

def debian(h, p, s, key):
    """PostgreSQL and Patroni from PGDG's apt repository."""
    trusted_key(h, "/etc/apt/keyrings/pgdg.asc", key, s.pgdg_fingerprint)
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

def redhat(h, p, s, key):
    """PostgreSQL and Patroni from PGDG's yum repositories."""
    path = "/etc/pki/rpm-gpg/PGDG-RPM-GPG-KEY"
    trusted_key(h, path, key, s.pgdg_yum_fingerprint or PGDG_YUM_KEYS[p.arch][1])
    file.content(h, path = "/etc/yum.repos.d/pgdg.repo", mode = "0644", _become = True,
        data = template.render(local.read(src = "patroni/templates/pgdg.repo").out.content,
            release = p.version.split(".")[0], pg_major = s.pg_major, key = path))
    # contrib is in Debian's server package: a member without it could not
    # lead a cluster that uses its extensions
    pkg.package(h, name = "postgresql%s-server" % s.pg_major, update_cache = True, _become = True)
    pkg.package(h, name = "postgresql%s-contrib" % s.pg_major, _become = True)
    pkg.package(h, name = "patroni", version = s.patroni_version, _become = True)
    pkg.package(h, name = "patroni-etcd", version = s.patroni_version, _become = True)

def member(s, hosts, h, p, etcd):
    """The packages, etcd, the certificates, the units and the configuration of one member."""
    name, f = h.name, LAYOUTS[p.family]
    (debian if p.family == "debian" else redhat)(h, p, s, etcd["key"])
    # a cluster made before stays on disk, never started. The unit patroni is
    # the module's own, which takes the place of the package's (below)
    own = f.service % s.pg_major if "%" in f.service else f.service
    service.service(h, name = own, state = "stopped", enabled = False, _become = True)

    # etcd, upstream, checked against the release's SHA256SUMS
    pkg.package(h, name = "tar", _become = True)
    opt = "/opt/etcd-v" + s.etcd_version
    file.download(h, url = etcd["url"], sha256 = etcd["sha256"], dest = "/root/" + etcd["file"], mode = "0600", _become = True)
    file.unpack(h, host_src = "/root/" + etcd["file"], dest = opt, creates = opt + "/etcd", strip = 1, _become = True)
    for tool in ["etcd", "etcdctl", "etcdutl"]:
        file.link(h, path = "/usr/local/bin/" + tool, target = opt + "/" + tool, force = True, _become = True)

    for d in ["/etc/patroni", TLS, "/var/lib/etcd"]:
        file.directory(h, path = d, _become = True)
    file.directory(h, path = f.data % s.pg_major, _become = "postgres")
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
            scope = s.scope, name = name, ip = h.address, sorting = sorting(s.pg_major),
            bin = f.bin % s.pg_major, data = f.data % s.pg_major,
            etcd_hosts = ",".join(["%s:2379" % m.address for m in hosts]),
            peers = [m.address for m in hosts], clients = s.clients, max_connections = s.max_connections,
            ttl = s.ttl, loop_wait = s.loop_wait, retry_timeout = s.retry_timeout,
            priority = s.priorities.get(name, 1),
            postgres = s.postgres_password, replicator = s.replicator_password))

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
