"""A Patroni cluster: PostgreSQL from PGDG, Patroni, and an etcd cluster
(etcd/cluster.star), on the same hosts or on others, over TLS. Debian, Ubuntu and RHEL-like hosts, in any mix; three or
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
load("//etcd/cluster.star", etcd = "cluster", etcd_settings = "settings")
load("//platform/platform.star", "platforms", "running")

REQUIRES = requires(sidera = "[0.13.0,)")

TOOLS = tools(
    required = ["gpg", "grep"],
    optional = ["psql"],
    provides = provides(packages = ["postgresql*", "patroni", "patroni-etcd", "python3-psycopg2"], tools = ["patronictl"]),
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

# the etcd of clusters made before 0.7.0, in the clear
PLAIN = "patroni-etcd"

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
        etcd_election = 1000,
        etcd_hosts = [],
        etcd_endpoints = [],
        etcd_ca = "",
        etcd_certs = {},
        etcd_keys = {}):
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
    etcd_hosts: where to install etcd: 1, 3 or 5 hosts (default: the
      members).
    etcd_endpoints: HOST:PORT of the members of an etcd that is there already,
      with TLS; none is installed.
    etcd_ca, etcd_certs, etcd_keys: as ca, certs and keys, for etcd, by the
      names of its hosts and of the members, its clients (default: ca, certs
      and keys). Whoever has a certificate of etcd_ca can change who leads.
    """
    if etcd_hosts and etcd_endpoints:
        fail("patroni: etcd_hosts installs an etcd, and etcd_endpoints names one that is there: give one of them")
    return struct(
        ca = ca, certs = certs, keys = keys,
        postgres_password = postgres_password, replicator_password = replicator_password,
        scope = scope, pg_major = pg_major, patroni_version = patroni_version,
        etcd_version = etcd_version, pgdg_fingerprint = pgdg_fingerprint,
        pgdg_yum_fingerprint = pgdg_yum_fingerprint, clients = clients, priorities = priorities, max_connections = max_connections,
        ttl = ttl, loop_wait = loop_wait, retry_timeout = retry_timeout,
        etcd_heartbeat = etcd_heartbeat, etcd_election = etcd_election, etcd_hosts = etcd_hosts, etcd_endpoints = etcd_endpoints,
        etcd_ca = etcd_ca or ca, etcd_certs = etcd_certs or certs, etcd_keys = etcd_keys or keys,
    )

def cluster(hosts, s):
    """Installs and starts the cluster; returns the name of its leader."""
    if len(hosts) not in [3, 5]:
        fail("patroni: %d hosts: a cluster has 3 or 5" % len(hosts))
    for h in hosts:
        if h.name not in s.certs or h.name not in s.keys or h.name not in s.etcd_certs or h.name not in s.etcd_keys:
            fail("patroni: no certificate or key for %s" % h.name)
    ps = platforms(hosts, sorted(LAYOUTS), "patroni")
    same_sorting(hosts, ps, s)
    keys = {}  # the keys of the packages, before any host changes
    for h in hosts:
        url = key_url(ps[h.name])
        if url not in keys:
            keys[url] = http.get(url = url).out.body

    # the pinned keys are checked here, before an etcd is touched
    join([spawn(packages, h, ps[h.name], s, keys[key_url(ps[h.name])]) for h in hosts])
    moving = leave_plain_etcd(s, hosts, ps)
    endpoints = s.etcd_endpoints or etcd(s.etcd_hosts or hosts, etcd_settings(
        ca = s.etcd_ca, certs = s.etcd_certs, keys = s.etcd_keys, version = s.etcd_version, name = s.scope,
        heartbeat = s.etcd_heartbeat, election = s.etcd_election))
    changed = join([spawn(member, s, hosts, h, ps[h.name], endpoints) for h in hosts])
    if moving:
        take_new_etcd(s, hosts)

    first = hosts[0]
    started = running(first, ps[first.name], "patroni")
    retry(lambda: leader(s, first), attempts = 90, delay = "2s")

    def up(h, changed):
        # one that ran already reads its new configuration, such as clients
        now = running(h, ps[h.name], "patroni")
        if changed and not now and not (h.name == first.name and started):
            service.reload(h, name = "patroni", _become = True)

    join([spawn(up, h, changed[i]) for i, h in enumerate(hosts)])
    return retry(lambda: ready(s, first, len(hosts)), attempts = 80, delay = "3s")

def key_url(p):
    """Where the key is that signs PGDG's packages for the platform p."""
    return PGDG_KEY if p.family == "debian" else PGDG_YUM + PGDG_YUM_KEYS[p.arch][0]

def data_of(s, p):
    """The data directory of a member on the platform p."""
    return LAYOUTS[p.family].data % s.pg_major + "/" + s.scope

def leave_plain_etcd(s, hosts, ps):
    """Stops the etcd in the clear of a cluster made before 0.7.0, if there is
    one, and returns whether there was. PostgreSQL goes on: automatic failover
    is paused first, on a cluster that is whole, and Patroni leaves the servers
    alone without its etcd then. What etcd held, Patroni writes again."""
    unit = "/etc/systemd/system/%s.service" % PLAIN
    old = [h for h in hosts if file.stat(h, path = unit, _become = True).out.exists]
    if not old:
        return False
    paused = lambda: all([cmd.query(h, src = "patroni/scripts/paused.sh", args = [data_of(s, ps[h.name])], ok_codes = [0, 1, 2], _become = "postgres").out.exit_code == 0 for h in hosts])
    # a run that stopped halfway has paused it already
    if not paused():
        ready(s, hosts[0], len(hosts))
        patronictl(s, hosts[0], ["pause", "--wait"])
        retry(lambda: paused() or fail("patroni: a member has not read the pause yet"), attempts = 30, delay = "2s")
    for h in old:
        service.service(h, name = PLAIN, state = "stopped", enabled = False, _become = True)
    return True

def take_new_etcd(s, hosts):
    """Restarts Patroni, and not PostgreSQL, on the new etcd: first where the
    primary is, which takes the lead again. Then automatic failover goes on."""
    primary = [h for h in hosts if cmd.query(h, script = 'psql -XAtc "select pg_is_in_recovery()"', _become = "postgres").out.stdout.strip() == "f"]
    if len(primary) != 1:
        fail("patroni: %d primaries: %s" % (len(primary), ", ".join([h.name for h in primary])))
    restart(primary[0])
    retry(lambda: leader(s, primary[0]), attempts = 60, delay = "2s")
    for h in hosts:
        if h.name != primary[0].name:
            restart(h)
    retry(lambda: ready(s, primary[0], len(hosts)), attempts = 60, delay = "2s")
    patronictl(s, primary[0], ["resume", "--wait"])
    for h in hosts:
        file.absent(h, path = "/etc/systemd/system/%s.service" % PLAIN, _become = True)

def restart(h):
    """Restarts Patroni on h, with its unit as it is now."""
    service.service(h, name = "patroni", enabled = True, daemon_reload = True, _become = True)
    service.restart(h, name = "patroni", _become = True)

def patronictl(s, h, args):
    """Runs patronictl on h, for the cluster of s."""
    cmd.sh(h, script = 'c=$1; shift; patronictl -c "$c" "$@"', args = ["/etc/patroni/%s.yml" % s.scope] + args, _become = "postgres")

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
    made = [h for h in hosts if file.stat(h, path = data_of(s, ps[h.name]) + "/PG_VERSION", _become = True).out.exists]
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

def packages(h, p, s, key):
    """PostgreSQL and Patroni on the platform p, from PGDG."""
    (debian if p.family == "debian" else redhat)(h, p, s, key)

def member(s, hosts, h, p, endpoints):
    """The certificates, the units and the configuration of one member.
    Returns whether the certificates or the configuration changed."""
    name, f = h.name, LAYOUTS[p.family]
    # a cluster made before stays on disk, never started. The unit patroni is
    # the module's own, which takes the place of the package's (below)
    own = f.service % s.pg_major if "%" in f.service else f.service
    service.service(h, name = own, state = "stopped", enabled = False, _become = True)

    for d in ["/etc/patroni", TLS]:
        file.directory(h, path = d, _become = True)
    file.directory(h, path = f.data % s.pg_major, _become = "postgres")
    file.content(h, path = "/etc/systemd/system/patroni.service", mode = "0644", _become = True,
        data = template.render(local.read(src = "patroni/templates/patroni.service").out.content, scope = s.scope))
    files = []
    files.append(file.content(h, path = TLS + "/ca.crt", data = s.ca, mode = "0644", _become = True))
    files.append(file.content(h, path = TLS + "/server.crt", data = s.certs[name], mode = "0644", owner = "postgres", group = "postgres", _become = True))
    files.append(file.content(h, path = TLS + "/server.key", secret_data = s.keys[name], mode = "0600", owner = "postgres", group = "postgres", _become = True))
    files.append(file.content(h, path = TLS + "/etcd-ca.crt", data = s.etcd_ca, mode = "0644", _become = True))
    files.append(file.content(h, path = TLS + "/etcd.crt", data = s.etcd_certs[name], mode = "0644", owner = "postgres", group = "postgres", _become = True))
    files.append(file.content(h, path = TLS + "/etcd.key", secret_data = s.etcd_keys[name], mode = "0600", owner = "postgres", group = "postgres", _become = True))
    files.append(file.content(h, path = "/etc/patroni/%s.yml" % s.scope, mode = "0600", owner = "postgres", group = "postgres", _become = True,
        secret_data = template.render(local.read(src = "patroni/templates/patroni.yml").out.content,
            scope = s.scope, name = name, ip = h.address, sorting = sorting(s.pg_major),
            bin = f.bin % s.pg_major, data = f.data % s.pg_major,
            etcd_hosts = ",".join(endpoints),
            peers = [m.address for m in hosts], clients = s.clients, max_connections = s.max_connections,
            ttl = s.ttl, loop_wait = s.loop_wait, retry_timeout = s.retry_timeout,
            priority = s.priorities.get(name, 1),
            postgres = s.postgres_password, replicator = s.replicator_password)))
    return any([f.changed for f in files])

def database(hosts, s, name, password):
    """A database, and the role of the same name that owns it and logs in with
    password, a secret; both are made if they are missing, and the password is
    set if it is another. hosts: the members of a running cluster."""
    if not name.replace("_", "").isalnum():
        fail("patroni: database %r: want letters, digits and _" % name)
    at = [h for h in hosts if h.name == leader(s, hosts[0])][0]
    cmd.ensure(at, src = "patroni/scripts/database.sh", args = [name, at.address], secret_env = {"PW": password}, _become = "postgres")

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
