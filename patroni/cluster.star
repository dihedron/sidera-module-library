"""Makes a PostgreSQL cluster that survives the loss of a host, with Patroni.

PostgreSQL and Patroni come from PGDG, the archive of the PostgreSQL project.
etcd, which holds who leads, comes from the module etcd: on the same hosts, on
others, or one that is there already. The hosts run Debian, Ubuntu or a
RHEL-like system, in any mix; they are three or five. Not Alpine: PGDG has no
packages for it.

  leader = cluster(hosts, settings())

The first host makes the first database, and the others copy it. The cluster makes
its certificates and passwords, or takes those that settings() is given: as their
contents (keys as secrets), not as paths, since a module from Git reads the files
of its own repository, not those of the project that loads it.
"""

load("@op//cmd", "cmd")
load("@op//file", "file")
load("@op//http", "http")
load("@op//local", "local")
load("@op//pkg", "pkg")
load("@op//service", "service")
load("//certs/certs.star", "authority", "certificate", "password", "same_authority")
load("//etcd/cluster.star", etcd = "cluster", etcd_authority = "own_authority", etcd_settings = "settings")
load("//platform/platform.star", "platforms", "running")

REQUIRES = requires(sidera = "[0.18.0,)")

TOOLS = tools(
    required = ["gpg", "grep"],
    optional = ["psql", "python3", "openssl", "mktemp"],
    provides = provides(packages = ["postgresql*", "patroni", "patroni-etcd", "python3-psycopg2"], tools = ["patronictl"]),
)

# The key that signs the packages of PGDG's apt repository.
PGDG_KEY = "https://www.postgresql.org/media/keys/ACCC4CF8.asc"
# Its fingerprint, which the module trusts and not the server that has the key.
PGDG_FINGERPRINT = "B97B0AFCAA1A47F044F244A07FCC7D46ACCC4CF8"

# Where PGDG has the keys of its yum repositories.
PGDG_YUM = "https://download.postgresql.org/pub/repos/yum/keys/"
# Those keys, one for each processor: the file and its fingerprint.
PGDG_YUM_KEYS = {
    "amd64": ("PGDG-RPM-GPG-KEY-RHEL", "D4BF08AE67A0B4C7A1DBCCD240BCA2B408B40D20"),
    "arm64": ("PGDG-RPM-GPG-KEY-AARCH64-RHEL", "B031F89FC983E98262906B6E177B343BB9738825"),
}

# Where each family keeps PostgreSQL: %s is the major version. service is the one
# of the package, which stays off, as Patroni starts PostgreSQL.
LAYOUTS = {
    "debian": struct(bin = "/usr/lib/postgresql/%s/bin", data = "/var/lib/postgresql/%s", service = "postgresql"),
    "redhat": struct(bin = "/usr/pgsql-%s/bin", data = "/var/lib/pgsql/%s", service = "postgresql-%s"),
}

# Where a member keeps the CA, its certificates and its keys.
TLS = "/etc/patroni/tls"

# The service of etcd in clusters made before version 0.7.0, without TLS.
PLAIN = "patroni-etcd"

def settings(
        ca = "",
        certs = {},
        keys = {},
        postgres_password = None,
        replicator_password = None,
        scope = "pg",
        pg_major = "17",
        patroni_version = "",
        etcd_version = "3.6.18",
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
        etcd_keys = {},
        secrets = "secrets"):
    """Collects what a cluster needs, for cluster().

    Without a ca the cluster makes its certificates and passwords: the CA and the
    passwords in the directory SECRETS/patroni-SCOPE of the project, those of etcd in
    SECRETS/etcd-SCOPE, and on each member keys that never leave it. Whoever has a
    certificate of the CA of etcd can change who leads: if the CA that you give for
    the databases signs for others too, give etcd one of its own.

    Args:
      ca (string): the PEM of the CA that signed the certificates of the members;
        empty: the cluster makes all three.
      certs (map[string, string]): by the name of the host, the PEM of each member's
        certificate: for its address and 127.0.0.1, as a server and as a client.
      keys (map[string, secret]): by the name of the host, the key of each.
      postgres_password (optional[secret]): the password of the superuser postgres;
        None: one is made, in postgres.password.
      replicator_password (optional[secret]): the password of the user that
        replicates; None: one is made, in replicator.password.
      scope (string): the name of the cluster, which its directories and files have
        too.
      pg_major (string): the major version of PostgreSQL. An existing cluster is not
        upgraded by another one.
      patroni_version (string): the version of Patroni, as the package manager names
        it; empty for the latest. Leave it empty on hosts of different families.
      etcd_version (string): the release of etcd.
      pgdg_fingerprint (string): the fingerprint of the key of PGDG's apt repository.
      pgdg_yum_fingerprint (string): that of the key of its yum repositories; empty
        for the one in PGDG_YUM_KEYS.
      clients (list[string]): the networks that may connect to the databases, besides
        the members, such as "192.0.2.0/24".
      priorities (map[string, int]): by the name of the host, which member is
        preferred as leader: the highest. A member not named has 1, and one with 0
        never leads.
      max_connections (int): how many connections PostgreSQL takes.
      ttl (int): for how many seconds a leader stays one without saying so: the
        longest time until another takes over begins with it.
      loop_wait (int): the seconds between two checks of Patroni.
      retry_timeout (int): for how many seconds Patroni tries etcd and PostgreSQL
        again before it gives up being the leader.
      etcd_heartbeat (int): the heartbeat of etcd, in milliseconds.
      etcd_election (int): the election timeout of etcd, in milliseconds.
      etcd_hosts (list[host]): where to install etcd: 1, 3 or 5 hosts. Empty: on the
        members.
      etcd_endpoints (list[string]): "ADDRESS:2379" of the members of an etcd that is
        there already, with TLS; none is installed then.
      etcd_ca (string): the PEM of the CA of etcd; empty for ca, or for one that is
        made if that is empty too.
      etcd_certs (map[string, string]): certificates of that CA, by the names of the
        hosts of etcd and of the members, which are its clients; empty for certs.
      etcd_keys (map[string, secret]): their keys; empty for keys.
      secrets (string): the directory of the project for what the cluster makes.

    Returns:
      struct: the settings, with a field for each argument.

    Fails:
      When both etcd_hosts and etcd_endpoints are given, certificates come without
      their CA, or etcd_endpoints without the CA of that etcd.

    Example:
      s = settings(
          ca = read("ca.crt"),
          certs = {h.name: read(h.name + ".crt") for h in hosts},
          keys = {h.name: secret("file:pki/%s.key" % h.name) for h in hosts},
          postgres_password = secret("env:PG_PASSWORD"),
          replicator_password = secret("env:REPL_PASSWORD"),
          clients = ["192.0.2.0/24"],
      )
    """
    if etcd_hosts and etcd_endpoints:
        fail("patroni: etcd_hosts installs an etcd, and etcd_endpoints names one that is there: give one of them")
    if (not ca and (certs or keys)) or (not etcd_ca and (etcd_certs or etcd_keys)):
        fail("patroni: certificates or keys without the CA that signed them")
    if etcd_endpoints and not (etcd_ca or ca):
        fail("patroni: etcd_endpoints needs etcd_ca, etcd_certs and etcd_keys: the etcd that is there has a CA already")
    return struct(
        ca = ca, certs = certs, keys = keys,
        postgres_password = postgres_password, replicator_password = replicator_password,
        scope = scope, pg_major = pg_major, patroni_version = patroni_version,
        etcd_version = etcd_version, pgdg_fingerprint = pgdg_fingerprint,
        pgdg_yum_fingerprint = pgdg_yum_fingerprint, clients = clients, priorities = priorities, max_connections = max_connections,
        ttl = ttl, loop_wait = loop_wait, retry_timeout = retry_timeout,
        etcd_heartbeat = etcd_heartbeat, etcd_election = etcd_election, etcd_hosts = etcd_hosts, etcd_endpoints = etcd_endpoints,
        etcd_ca = etcd_ca or ca, etcd_certs = etcd_certs or certs, etcd_keys = etcd_keys or keys,
        secrets = secrets,
    )

def cluster(hosts, s):
    """Makes the cluster, or brings it to its settings.

    It installs the packages, makes etcd, writes the configuration of each member,
    and starts Patroni on the first host, which makes the database, and then on the
    others, which copy it. Members that have the database already, as after
    uninstall(), start together and go on with it. Replication is synchronous: a
    commit waits for one of the others.

    On a cluster that is there, a change such as a new certificate or other clients
    is read by Patroni without a restart. A second run changes nothing. A cluster
    made before version 0.7.0 moves to an etcd with TLS, and goes on serving.

    Args:
      hosts (list[host]): the members: 3 or 5. The first one matters only for a new
        cluster.
      s (struct): what settings() returned.

    Returns:
      string: the name of the leader, once every other member streams from it;
      "simulated" in a simulation of a new cluster.

    Fails:
      Before anything changes: for another number of hosts, a host without a
      certificate or a key when a CA is given, a member that trusts another CA or
      has other passwords than those in the project, a system that is not supported, or databases whose order
      of text would differ between the hosts. Later: when a signing key has not its
      fingerprint, or the cluster is not whole within four minutes; run it again once
      the cause is gone.

    Example:
      name = cluster(hosts, settings(scope = "shop"))
    """
    if len(hosts) not in [3, 5]:
        fail("patroni: %d hosts: a cluster has 3 or 5" % len(hosts))
    for h in hosts:
        if (s.ca and (h.name not in s.certs or h.name not in s.keys)) or (s.etcd_ca and (h.name not in s.etcd_certs or h.name not in s.etcd_keys)):
            fail("patroni: no certificate or key for %s" % h.name)
    ps = platforms(hosts, sorted(LAYOUTS), "patroni")
    join([spawn(strict, h, s) for h in hosts])
    told = same_sorting(hosts, ps, s)
    own = own_secrets(hosts, s)
    keys = {}  # the keys of the packages, before any host changes
    for h in hosts:
        url = key_url(ps[h.name])
        if url not in keys:
            keys[url] = http.get(url = url).out.body

    # the pinned keys are checked here, before an etcd is touched
    join([spawn(packages, h, ps[h.name], s, keys[key_url(ps[h.name])]) for h in hosts])
    moving = leave_plain_etcd(s, hosts, ps)
    # etcd first: Patroni does not start without it. It has the name of the cluster.
    endpoints = s.etcd_endpoints or etcd(s.etcd_hosts or hosts, _etcd(s))
    # All the members at once: this configures, and starts nothing.
    changed = join([spawn(member, s, hosts, h, ps[h.name], endpoints, own) for h in hosts])
    if not file.stat(hosts[0], path = "/etc/patroni/%s.yml" % s.scope, _become = True).out.exists:
        # only in a simulation, which writes nothing: there is no cluster to wait for
        log.info("patroni: a new cluster: the rest needs the programs, which a simulation does not install")
        return "simulated"
    if moving:
        take_new_etcd(s, hosts)

    # The first one alone, until it leads: another that started now could make a
    # database of its own. Members that have one have to choose their leader together.
    first = hosts[0]
    initial = [h for h in hosts if _made(h, ps[h.name], s)] or [first]
    started = {h.name: True for h, new in zip(initial, join([spawn(running, h, ps[h.name], "patroni") for h in initial])) if new}
    retry(lambda: leader(s, first), attempts = 90, delay = "2s")
    if not told:
        retry(lambda: same_sorting(hosts, ps, s), attempts = 60, delay = "2s")

    def up(h, changed):
        # one that ran already reads its new configuration, such as clients
        now = running(h, ps[h.name], "patroni")
        if changed and not now and h.name not in started:
            service.reload(h, name = "patroni", _become = True)

    # The others copy the database of the leader, or go on from what they have.
    join([spawn(up, h, changed[i]) for i, h in enumerate(hosts)])
    return retry(lambda: ready(s, first, len(hosts)), attempts = 80, delay = "3s")

def strict(h, s):
    """Refuses a certificate that Python on a host would not take from a member.

    Patroni is written in Python, whose version 3.13 began to refuse certificates that
    older ones took: those of a CA without the extension keyUsage, for one. Without
    this, Patroni would wait for an etcd that it does not trust. It changes nothing.

    Args:
      h (host): the host.
      s (struct): what settings() returned. Certificates that the cluster makes are right.

    Fails:
      With what is wrong, when Patroni on this host would refuse a certificate.

    Example:
      strict(h, s)
    """
    for ca, certs in [(s.ca, s.certs), (s.etcd_ca, s.etcd_certs)]:
        if ca:
            wrong = cmd.query(h, src = "patroni/scripts/strict.sh", args = [ca, certs[h.name]]).out.stdout.strip()
            if wrong:
                fail("patroni: %s: Python 3.13 and later refuse the certificate, or its CA: %s. Make the CA again, with basicConstraints = CA:TRUE and keyUsage = keyCertSign, and the certificates from it" % (h.name, wrong))

def _etcd(s):
    """The settings of the etcd of a cluster, which has its name."""
    return etcd_settings(
        ca = s.etcd_ca, certs = s.etcd_certs, keys = s.etcd_keys, version = s.etcd_version, name = s.scope,
        heartbeat = s.etcd_heartbeat, election = s.etcd_election, secrets = s.secrets,
    )

def own_secrets(hosts, s):
    """Keeps in the project what the settings leave to the cluster.

    That is a CA for the databases, another for etcd, and the two passwords. It
    changes no host.

    Args:
      hosts (list[host]): the members.
      s (struct): what settings() returned.

    Returns:
      struct: ca and etcd, each what authority() of the module certs returns, or None
        if the certificates are given; postgres and replicator, the passwords, given
        or made, which are None in a simulation that would make them.

    Fails:
      When a member trusts another CA than the one in the project, or has another
      password than the one that is made here.

    Example:
      own = own_secrets(hosts, settings(scope = "shop"))
    """
    ca = None if s.ca else authority(s.secrets, "patroni-" + s.scope)
    if ca:
        same_authority(hosts, TLS + "/ca.crt", ca)
    etcd_ca = None if s.etcd_ca else etcd_authority(_etcd(s))
    if etcd_ca:
        same_authority(hosts, TLS + "/etcd-ca.crt", etcd_ca)
    # the passwords have the directory of the cluster also when its CA is given
    at = ca or struct(dir = "%s/patroni-%s" % (s.secrets, s.scope))
    made = {}
    for name, given in [("postgres", s.postgres_password), ("replicator", s.replicator_password)]:
        made[name] = given or password(at, name + ".password")
        if not given and made[name]:
            # A cluster made with others would get this one in its settings only, and
            # not in its database.
            for h in hosts:
                cmd.ensure(h, src = "patroni/scripts/password.sh", args = ["/etc/patroni/%s.yml" % s.scope], secret_env = {"PW": made[name]}, _become = True)
    return struct(ca = ca, etcd = etcd_ca, **made)

def key_url(p):
    """Tells where the key is that signs PGDG's packages.

    Args:
      p (struct): the platform of a host, from platforms().

    Returns:
      string: the address of the key.

    Example:
      key = http.get(url = key_url(ps[h.name])).out.body
    """
    return PGDG_KEY if p.family == "debian" else PGDG_YUM + PGDG_YUM_KEYS[p.arch][0]

def data_of(s, p):
    """Tells where a member keeps its database.

    Args:
      s (struct): the settings; pg_major and scope count.
      p (struct): the platform of the member, from platforms().

    Returns:
      path: the data directory, such as "/var/lib/postgresql/17/pg".

    Example:
      file.stat(h, path = data_of(s, ps[h.name]) + "/PG_VERSION", _become = True)
    """
    return LAYOUTS[p.family].data % s.pg_major + "/" + s.scope

def leave_plain_etcd(s, hosts, ps):
    """Stops the etcd without TLS of a cluster made before version 0.7.0.

    PostgreSQL goes on. Automatic failover is paused first, on a cluster that is
    whole, as Patroni leaves the servers alone then when etcd is gone. What etcd
    held, Patroni writes again into the new one. take_new_etcd() ends the pause; in
    between nothing takes the place of a leader that fails.

    Args:
      s (struct): what settings() returned.
      hosts (list[host]): the members.
      ps (map[string, struct]): their platforms, from platforms().

    Returns:
      bool: whether there was such an etcd, and so whether take_new_etcd() has to
        follow.

    Fails:
      When the cluster is not whole; nothing is changed then.

    Example:
      moving = leave_plain_etcd(s, hosts, ps)
    """
    unit = "/etc/systemd/system/%s.service" % PLAIN
    old = [h for h in hosts if file.stat(h, path = unit, _become = True).out.exists]
    if not old:
        return False
    paused = lambda: all([cmd.query(h, src = "patroni/scripts/paused.sh", args = [data_of(s, ps[h.name])], ok_codes = [0, 1, 2], _become = "postgres").out.exit_code == 0 for h in hosts])
    # a run that stopped halfway has paused it already
    if not paused():
        ready(s, hosts[0], len(hosts))
        # With --wait it returns when the leader knows; the others are asked below, since
        # one that does not know would stop its server without etcd.
        patronictl(s, hosts[0], ["pause", "--wait"])
        retry(lambda: paused() or fail("patroni: a member has not read the pause yet"), attempts = 30, delay = "2s")
    # From here on Patroni has no etcd, and does nothing.
    for h in old:
        service.service(h, name = PLAIN, state = "stopped", enabled = False, _become = True)
    return True

def take_new_etcd(s, hosts):
    """Has Patroni use the new etcd, and ends the pause of leave_plain_etcd().

    Patroni restarts, and PostgreSQL does not: first where the primary is, which
    takes the lead again, then on the others. When the cluster is whole, automatic
    failover goes on, and the old service is removed.

    Args:
      s (struct): what settings() returned.
      hosts (list[host]): the members.

    Fails:
      When there is not exactly one primary, or the cluster is not whole after two
      minutes. Failover is still paused then: run the course again.

    Example:
      if moving:
          take_new_etcd(s, hosts)
    """
    # Asked of PostgreSQL itself: Patroni cannot say who leads without etcd.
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
    """Restarts Patroni on a host, with its service as it is written now.

    On a cluster that is not paused, PostgreSQL restarts with it.

    Args:
      h (host): the member.

    Example:
      restart(h)
    """
    service.service(h, name = "patroni", enabled = True, daemon_reload = True, _become = True)
    service.restart(h, name = "patroni", _become = True)

def patronictl(s, h, args):
    """Runs a command of patronictl, one that changes the cluster.

    To read, use members().

    Args:
      s (struct): the settings; only scope counts.
      h (host): the member to run it on.
      args (list[string]): the command and its arguments.

    Returns:
      struct: the result of the operation; skipped is True in a simulation.

    Fails:
      When the command fails.

    Example:
      patronictl(s, hosts[0], ["pause", "--wait"])
    """
    return cmd.sh(h, script = 'c=$1; shift; patronictl -c "$c" "$@"', args = ["/etc/patroni/%s.yml" % s.scope] + args, _become = "postgres")

def sorting(pg_major):
    """Chooses the order of text of a new cluster, as options of initdb.

    The others copy the indexes of the leader byte for byte, so every member must
    sort alike, and the C libraries of different systems do not. The order is
    PostgreSQL's own, C.UTF-8, or that of the bytes before version 17.

    Args:
      pg_major (string): the major version of PostgreSQL.

    Returns:
      list[string]: the options, as Patroni writes them: "NAME: VALUE".

    Example:
      sorting("17")   # ["locale: C", "locale-provider: builtin", "builtin-locale: C.UTF-8"]
    """
    return ["locale: C"] + (["locale-provider: builtin", "builtin-locale: C.UTF-8"] if int(pg_major) >= 17 else [])

def _made(h, p, s):
    """Whether a member has a database of the cluster, running or not."""
    return file.stat(h, path = data_of(s, p) + "/PG_VERSION", _become = True).out.exists

def same_sorting(hosts, ps, s):
    """Refuses hosts on which the indexes of the cluster would break.

    That is when the hosts run different systems and a database of a cluster made
    before takes the order of its text from the system. A search in an index would
    then miss rows on some of the hosts, without an error. It changes nothing.

    Args:
      hosts (list[host]): the members.
      ps (map[string, struct]): their platforms, from platforms().
      s (struct): what settings() returned.

    Returns:
      bool: False when it cannot be told yet: the database is there, and no host has
        the service patroni, as after uninstall(). Ask again when PostgreSQL runs.

    Fails:
      When there is such a database, or the members are only stopped, so that it
      cannot be told.

    Example:
      same_sorting(hosts, platforms(hosts, ["debian", "redhat"], "patroni"), s)
    """
    # a minor release of a RHEL-like system keeps its C library
    if len({(p.os_id, p.version.split(".")[0] if p.family == "redhat" else p.version): True for p in ps.values()}) == 1:
        return True
    made = [h for h in hosts if _made(h, ps[h.name], s)]
    if made and not any([file.stat(h, path = "/etc/systemd/system/patroni.service", _become = True).out.exists for h in made]):
        return False
    # psql's code 2: the server of this member is down
    answers = [(h, cmd.query(h, src = "patroni/scripts/sorting.sh", ok_codes = [0, 2], _become = "postgres").out) for h in made]
    if made and all([a.exit_code == 2 for _, a in answers]):
        fail("patroni: the cluster %s exists, and PostgreSQL runs on none of its members: start it, so that the order of its databases' text can be checked" % s.scope)
    for h, a in answers:
        unsafe = a.stdout.split()
        if unsafe:
            fail("patroni: %s: the order of text of the databases %s comes from the system, and the hosts run different ones: indexes would break. Keep the cluster on one system and version, or make a new cluster and load a dump into it" % (h.name, ", ".join(unsafe)))
    return True

def trusted_key(h, path, key, want):
    """Installs the key that signs a repository, if its fingerprint is the right one.

    The key is judged before it is written: a wrong one is never trusted, and the
    one in place stays. A file with a second key in it is refused too, as the
    repository would trust both.

    Args:
      h (host): the host.
      path (path): where the key goes.
      key (string): the key, as the repository gives it.
      want (string): its fingerprint, without spaces.

    Fails:
      When the key has another fingerprint.

    Example:
      trusted_key(h, "/etc/apt/keyrings/pgdg.asc", key, PGDG_FINGERPRINT)
    """
    found = cmd.query(h, src = "patroni/scripts/fingerprints.sh", args = [key]).out.stdout.split()
    if found != [want]:
        fail("%s: the PGDG signing key is %s, not the pinned %s" % (h.name, " and ".join(found) or "not a key", want))
    file.content(h, path = path, data = key, mode = "0644", _become = True)

def debian(h, p, s, key):
    """Installs PostgreSQL and Patroni from PGDG's apt repository.

    packages() calls it, and gives it what redhat() takes too.

    Args:
      h (host): the host.
      p (struct): its platform; not used here.
      s (struct): the settings: the versions and the fingerprint.
      key (string): the key that signs the repository.

    Fails:
      When the key has another fingerprint, or a package is not there.

    Example:
      debian(h, ps[h.name], s, key)
    """
    trusted_key(h, "/etc/apt/keyrings/pgdg.asc", key, s.pgdg_fingerprint)
    codename = cmd.query(h, script = """awk -F= '$1 == "VERSION_CODENAME" { gsub(/"/, "", $2); print $2 }' /etc/os-release""").out.stdout.strip()
    # The repository, for the release of this system, with this key only.
    file.content(h, path = "/etc/apt/sources.list.d/pgdg.sources", mode = "0644", _become = True,
        data = template.render(local.read(src = "patroni/templates/pgdg.sources").out.content, codename = codename))
    # the server package makes a cluster, main, and starts it on 5432, unless
    # postgresql-common says not to: Patroni makes its own
    pkg.package(h, name = "postgresql-common", update_cache = True, _become = True)
    file.line(h, path = "/etc/postgresql-common/createcluster.conf", line = "create_main_cluster = false",
              match = "^#?\\s*create_main_cluster", _become = True)
    # The server, Patroni, and what lets Patroni talk to the server.
    pkg.package(h, name = "postgresql-" + s.pg_major, _become = True)
    pkg.package(h, name = "patroni", version = s.patroni_version, _become = True)
    pkg.package(h, name = "python3-psycopg2", _become = True)

def redhat(h, p, s, key):
    """Installs PostgreSQL and Patroni from PGDG's yum repositories.

    packages() calls it.

    Args:
      h (host): the host.
      p (struct): its platform: the release and the processor count.
      s (struct): the settings: the versions and the fingerprint.
      key (string): the key that signs the repositories.

    Fails:
      When the key has another fingerprint, or a package is not there.

    Example:
      redhat(h, ps[h.name], s, key)
    """
    path = "/etc/pki/rpm-gpg/PGDG-RPM-GPG-KEY"
    trusted_key(h, path, key, s.pgdg_yum_fingerprint or PGDG_YUM_KEYS[p.arch][1])
    # The repositories, for this release and this version of PostgreSQL.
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
    """Installs PostgreSQL and Patroni on a host, and starts neither.

    Args:
      h (host): the host.
      p (struct): its platform, from platforms().
      s (struct): what settings() returned.
      key (string): the key that signs the packages, from key_url().

    Fails:
      When the key has another fingerprint, or a package is not there.

    Example:
      packages(h, ps[h.name], s, key)
    """
    (debian if p.family == "debian" else redhat)(h, p, s, key)

def member(s, hosts, h, p, endpoints, own):
    """Configures one member: its certificates, its service and its settings.

    It starts nothing: cluster() does.

    Args:
      s (struct): what settings() returned.
      hosts (list[host]): all the members, which may connect to each other.
      h (host): this one.
      p (struct): its platform, from platforms().
      endpoints (list[string]): where etcd is, "ADDRESS:2379" for each member.
      own (struct): what own_secrets() returned.

    Returns:
      bool: whether the certificates or the settings changed, so that a Patroni that
        runs has to read them again.

    Example:
      changed = member(s, hosts, h, ps[h.name], endpoints, own_secrets(hosts, s))
    """
    name, f = h.name, LAYOUTS[p.family]
    # a cluster made before stays on disk, never started. The unit patroni is
    # the module's own, which takes the place of the package's (below)
    packaged = f.service % s.pg_major if "%" in f.service else f.service
    service.service(h, name = packaged, state = "stopped", enabled = False, _become = True)

    # The directories, and the service patroni. The data belongs to postgres, which
    # Patroni runs as.
    for d in ["/etc/patroni", TLS]:
        file.directory(h, path = d, _become = True)
    file.directory(h, path = f.data % s.pg_major, _become = "postgres")
    file.content(h, path = "/etc/systemd/system/patroni.service", mode = "0644", _become = True,
        data = template.render(local.read(src = "patroni/templates/patroni.service").out.content, scope = s.scope))
    # What Patroni has to read again when it changes: the certificates for the
    # databases, those for etcd, and its own settings, which hold the passwords. Only
    # postgres reads the keys and the settings.
    files = []
    for ca, pem, cert, key, own_ca, copy in [
        ("ca", s.ca, s.certs.get(name), s.keys.get(name), own.ca, ""),
        ("etcd-ca", s.etcd_ca, s.etcd_certs.get(name), s.etcd_keys.get(name), own.etcd, name + "-client"),
    ]:
        at = TLS + ("/etcd" if copy else "/server")
        if own_ca:
            # a client of etcd needs no address
            pem, cert = own_ca.pem, certificate(h, own_ca, at + ".key", "postgres", "postgres", "0600", [] if copy else [h.address, "127.0.0.1"], file = copy)
        else:
            files.append(file.content(h, path = at + ".key", secret_data = key, mode = "0600", owner = "postgres", group = "postgres", _become = True))
        files.append(file.content(h, path = "%s/%s.crt" % (TLS, ca), data = pem, mode = "0644", _become = True))
        files.append(file.content(h, path = at + ".crt", data = cert, mode = "0644", owner = "postgres", group = "postgres", _become = True))
    if not own.postgres or not own.replicator:
        log.info("patroni: /etc/patroni/%s.yml on %s: with passwords that the run makes" % (s.scope, name))
        return True
    files.append(file.content(h, path = "/etc/patroni/%s.yml" % s.scope, mode = "0600", owner = "postgres", group = "postgres", _become = True,
        secret_data = template.render(local.read(src = "patroni/templates/patroni.yml").out.content,
            scope = s.scope, name = name, ip = h.address, sorting = sorting(s.pg_major),
            bin = f.bin % s.pg_major, data = f.data % s.pg_major,
            etcd_hosts = ",".join(endpoints),
            peers = [m.address for m in hosts], clients = s.clients, max_connections = s.max_connections,
            ttl = s.ttl, loop_wait = s.loop_wait, retry_timeout = s.retry_timeout,
            priority = s.priorities.get(name, 1),
            postgres = own.postgres, replicator = own.replicator)))
    return any([f.changed for f in files])

def database(hosts, s, name, password):
    """Makes a database, and the role of the same name that owns it.

    The role logs in with the password, from the members and from the networks of
    clients. What is there stays; only the password is set, if it is another. A
    second run changes nothing.

    Args:
      hosts (list[host]): the members of a cluster that runs.
      s (struct): the settings; only scope counts.
      name (string): the database and the role: letters, digits and _.
      password (secret): the password of the role.

    Fails:
      When name has other characters, or there is no leader.

    Example:
      database(hosts, s, "shop", secret("env:SHOP_PASSWORD"))
    """
    if not name.replace("_", "").isalnum():
        fail("patroni: database %r: want letters, digits and _" % name)
    # Only the leader takes changes.
    at = [h for h in hosts if h.name == leader(s, hosts[0])][0]
    cmd.ensure(at, src = "patroni/scripts/database.sh", args = [name, at.address], secret_env = {"PW": password}, _become = "postgres")

def members(s, h):
    """Lists the members, as Patroni sees them.

    Args:
      s (struct): the settings; only scope counts.
      h (host): the member to ask.

    Returns:
      list[dict]: for each member what patronictl gives: Member, Host, Role, State,
        TL and more.

    Fails:
      When h does not answer, or etcd has no majority.

    Example:
      down = [m["Member"] for m in members(s, hosts[0]) if m["State"] == "stopped"]
    """
    out = cmd.query(h, script = 'patronictl -c "$1" list -f json', args = ["/etc/patroni/%s.yml" % s.scope], _become = "postgres").out.stdout
    return json.decode(out or "[]")

def leader(s, h):
    """Finds the member that leads.

    Args:
      s (struct): the settings; only scope counts.
      h (host): the member to ask.

    Returns:
      string: the name of the leader. It may still be starting: ready() tells.

    Fails:
      When there is none.

    Example:
      log.info("the leader is " + leader(s, hosts[0]))
    """
    for m in members(s, h):
        if m["Role"] == "Leader":
            return m["Member"]
    fail("patroni: no leader yet")

def ready(s, h, n):
    """Fails unless the cluster is whole: a leader that runs, and all the others with it.

    The others have to stream, and to be ones that may take over without a loss. Use
    it with retry(), to wait for the cluster.

    Args:
      s (struct): the settings; only scope counts.
      h (host): the member to ask.
      n (int): how many members the cluster has.

    Returns:
      string: the name of the leader.

    Fails:
      When a member is missing or late; the error has the state of each.

    Example:
      name = retry(lambda: ready(s, hosts[0], len(hosts)), attempts = 80, delay = "3s")
    """
    ms = members(s, h)
    leaders = [m for m in ms if m["Role"] == "Leader" and m["State"] == "running"]
    standbys = [m for m in ms if m["Role"] == "Quorum Standby" and m["State"] == "streaming"]
    if len(leaders) != 1 or len(standbys) != n - 1:
        fail("patroni: not ready: %s" % ", ".join(["%s %s %s" % (m["Member"], m["Role"], m["State"]) for m in ms]))
    return leaders[0]["Member"]
