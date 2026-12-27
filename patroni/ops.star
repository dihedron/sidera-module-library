"""Looks after a cluster made by cluster.star, on the hosts of any fleet.

status() says how each member is and which one leads, and changes nothing.
stop() takes one member out, the leader too, and rejoin() brings it back.
upgrade() moves PostgreSQL and Patroni to newer minor versions while clients go
on, and uninstall() removes the software, and the data only if it is told to.

The functions take the same two values: hosts, all the members of the cluster,
the stopped ones too, and s, its settings, of which only the named fields count.

Only Patroni stops, and PostgreSQL with it: the etcd of a host goes on, and
keeps its vote on who leads.
"""

load("@op//cmd", "cmd")
load("@op//file", "file")
load("@op//pkg", "pkg")
load("@op//service", "service")
load("//etcd/ops.star", etcd_uninstall = "uninstall")
load("//patroni/cluster.star", "LAYOUTS", "TLS", "data_of", "leader", "members", "patronictl", "ready")
load("//patroni/drill.star", "another")
load("//platform/platform.star", "numbers", "platforms", "removed")

REQUIRES = requires(sidera = "[0.13.0,)")

TOOLS = tools(
    # optional: uninstall() also runs where they are gone already
    optional = ["grep", "patronictl", "postgres"],
    provides = provides(packages = ["postgresql*", "patroni", "patroni-etcd"]),
)

# The packages that upgrade() and uninstall() treat, by family; %s is the major
# version of PostgreSQL. What other software may use too is not among them.
PACKAGES = {
    "debian": struct(postgresql = ["postgresql-%s"], patroni = ["patroni"]),
    "redhat": struct(postgresql = ["postgresql%s-server", "postgresql%s-contrib"], patroni = ["patroni", "patroni-etcd"]),
}

# The repository of PGDG and its key, as cluster.star writes them.
REPOSITORY = {
    "debian": ["/etc/apt/sources.list.d/pgdg.sources", "/etc/apt/keyrings/pgdg.asc"],
    "redhat": ["/etc/yum.repos.d/pgdg.repo", "/etc/pki/rpm-gpg/PGDG-RPM-GPG-KEY"],
}

def _one(hosts, name):
    """Finds a member by its name.

    Args:
      hosts (list[host]): the members.
      name (string): the one to find.

    Returns:
      host: that member.

    Fails:
      When there is none.
    """
    for h in hosts:
        if h.name == name:
            return h
    fail("%s is not a member: want one of %s" % (name, ", ".join([h.name for h in hosts])))

def _seen(hosts, s):
    """Asks one member after another for the list of them all.

    A member whose Patroni is stopped can answer too, as the list is in etcd.

    Args:
      hosts (list[host]): the members.
      s (struct): the settings; only scope counts.

    Returns:
      optional[map[string, dict]]: by its name, each member that takes part, as
        members() gives it; None when nobody answers.
    """
    for h in hosts:
        got = attempt(members, s, h)
        if got.ok:
            return {m["Member"]: m for m in got.value}
        log.debug("no answer from " + h.name, error = str(got.error))
    return None

def _up(m):
    """Whether a member works: it leads, or streams from the one that does."""
    return m["State"] == ("running" if m["Role"] == "Leader" else "streaming")

def status(hosts, s):
    """Says which member leads, and how each of them is.

    It changes nothing, and needs one host only that answers.

    Args:
      hosts (list[host]): all the members.
      s (struct): the settings; only scope, the name of the cluster, counts.

    Returns:
      dict: "leader", the name of the leader, or None; and "members", from the name
        of each to a text such as "Leader, running", "Quorum Standby, streaming" or
        "Replica, stopped"; a while after it stopped, a member is "not in the cluster". When no host answers,
        because etcd has lost its majority, each is "unknown".

    Example:
      log.info(str(status(hosts, struct(scope = "pg"))))
    """
    seen = _seen(hosts, s)
    if seen == None:
        log.warn("the cluster %s does not answer: a majority of its etcd must run" % s.scope)
        return {"leader": None, "members": {h.name: "unknown" for h in hosts}}
    leads = [n for n, m in seen.items() if m["Role"] == "Leader"]
    return {
        "leader": leads[0] if leads else None,
        "members": {h.name: "%s, %s" % (seen[h.name]["Role"], seen[h.name]["State"]) if h.name in seen else "not in the cluster" for h in hosts},
    }

def switchover(hosts, s, old):
    """Hands the lead to another member, in order, so that nothing is lost.

    Patroni chooses the standby, among those that have every write. Clients lose
    their connections for a few seconds, and find the new leader. The old one goes
    on as a standby.

    Args:
      hosts (list[host]): all the members.
      s (struct): the settings; only scope counts.
      old (string): the member that leads.

    Returns:
      optional[string]: the new leader; None in a simulation.

    Fails:
      When old does not lead, or no standby can take over; nothing is changed then.
      When there is no other leader after two minutes.

    Example:
      new = switchover(hosts, s, leader(s, hosts[0]))
    """
    at = _one(hosts, old)
    if patronictl(s, at, ["switchover", "--leader", old, "--force"]).skipped:
        return None
    return retry(lambda: another(s, at, old), attempts = 60, delay = "2s")

def stop(hosts, s, name):
    """Takes a member out of the cluster, until rejoin().

    If it leads, another member takes over first, so no write is lost. Then its
    Patroni stops, and PostgreSQL with it; neither starts at boot. A member that is
    stopped already stays so.

    Args:
      hosts (list[host]): all the members.
      s (struct): the settings; only scope counts.
      name (string): the member to stop; "leader" is the one that leads now.

    Returns:
      dict: "stopped", its name, and "leader", the one that leads now; in a
        simulation, the one that leads before.

    Fails:
      When name is no member, the cluster does not answer, or less than a majority of
      the members would work without it; nothing is changed then.

    Example:
      stop(hosts, struct(scope = "pg"), "db2")
    """
    if name != "leader":
        _one(hosts, name)  # before it asks the cluster
    seen = _seen(hosts, s)
    if seen == None:
        fail("patroni: the cluster %s does not answer: %s stays as it is" % (s.scope, name))
    leads = ([n for n, m in seen.items() if m["Role"] == "Leader"] or [None])[0]
    if name == "leader":
        name = leads or fail("patroni: no member of %s leads now" % s.scope)
    node = _one(hosts, name)
    left = [n for n, m in seen.items() if n != name and _up(m)]
    # Patroni lists one that has stopped for a while.
    if name in seen and seen[name]["State"] != "stopped" and len(left) * 2 <= len(hosts):
        fail("patroni: without %s, %d of %d members would work, less than a majority: bring the others back first" % (name, len(left), len(hosts)))
    if name == leads:
        leads = switchover(hosts, s, name) or name
    service.service(node, name = "patroni", state = "stopped", enabled = False, _become = True)
    return {"stopped": name, "leader": leads}

def rejoin(hosts, s, name, reinit = False):
    """Brings a member back, and waits until it has caught up.

    One that has been out for long may need what the leader no longer keeps. It
    then never streams, and this function says so after four minutes: reinit
    makes its copy of the database again.

    Args:
      hosts (list[host]): all the members.
      s (struct): the settings; only scope counts.
      name (string): the member to bring back. One that runs already stays as it is.
      reinit (bool): delete the database of this member, and copy the leader's. A
        member that leads is refused.

    Returns:
      dict: what status() gives; in a simulation, that of the others.

    Fails:
      When name is no member; nothing is changed then. When it does not stream, or
      lead, after four minutes.

    Example:
      rejoin(hosts, struct(scope = "pg"), "db2")
    """
    node = _one(hosts, name)
    if not is_known(service.service(node, name = "patroni", state = "started", enabled = True, _become = True).out.active):
        return status([h for h in hosts if h.name != name], s)  # simulate: it is still stopped
    if reinit:
        # Patroni has to know the member before it can be told to begin again.
        seen = retry(lambda: _listed(node, s), attempts = 30, delay = "2s")
        if seen["Role"] == "Leader":
            fail("patroni: %s leads: its database is the one that the others copy" % name)
        patronictl(s, node, ["reinit", s.scope, name, "--force", "--wait"])
    retry(lambda: _joined(node, s), attempts = 80, delay = "3s")
    return status(hosts, s)

def _listed(node, s):
    """Gives a member as the cluster lists it, and fails if it does not."""
    for m in members(s, node):
        if m["Member"] == node.name:
            return m
    fail("patroni: %s is not in the cluster yet" % node.name)

def _joined(node, s):
    """Fails unless a member leads, or streams from the leader."""
    m = _listed(node, s)
    # A "Replica" that streams is not yet one that may take over without a loss.
    if not _up(m) or m["Role"] == "Replica":
        fail("patroni: %s is %s, %s: if it stays so, the leader may no longer keep what it missed: give reinit = true, which copies the database again" % (node.name, m["Role"], m["State"]))

def versions(s, h, p):
    """Tells the versions of a member that runs, and those installed on its host.

    They differ between the installation of new packages and the restart.

    Args:
      s (struct): the settings; scope and pg_major count.
      h (host): the member.
      p (struct): its platform, from platforms().

    Returns:
      struct: postgresql and patroni, the versions that run, and
        postgresql_installed and patroni_installed.

    Fails:
      When Patroni or PostgreSQL does not answer.

    Example:
      log.info(versions(s, h, ps[h.name]).postgresql)
    """
    out = cmd.query(h, src = "patroni/scripts/versions.sh", _become = "postgres",
                    args = ["/etc/patroni/%s.yml" % s.scope, s.scope, h.name, LAYOUTS[p.family].bin % s.pg_major]).out.stdout.split()
    if len(out) != 4:
        fail("patroni: %s does not tell its versions: %s" % (h.name, " ".join(out) or "no answer"))
    return struct(postgresql = out[0], postgresql_installed = out[1], patroni = out[2], patroni_installed = out[3])

def upgrade(hosts, s, pg_version = "", patroni_version = ""):
    """Moves PostgreSQL and Patroni to newer versions, while clients go on.

    One member at a time: the standbys first, then another one takes the lead and
    the old leader follows. The next begins when the cluster is whole again, so a
    version that does not start stops the upgrade at the first standby. A run
    that broke off goes on where it was.

    PostgreSQL stays at its major version. etcd has an upgrade of its own, in
    etcd/ops.star. No backup is taken.

    Args:
      hosts (list[host]): all the members.
      s (struct): the settings; scope and pg_major count.
      pg_version (string): the version of PostgreSQL, such as "17.12"; empty: the
        newest of PGDG.
      patroni_version (string): the version of Patroni; empty: the newest of PGDG.

    Returns:
      dict: "leader", the one that leads now; and "versions", from the name of each
        member to a text such as "PostgreSQL 17.12, Patroni 5.0.0".

    Fails:
      Before anything changes: when the cluster is not whole, pg_version is of another
      major version, or a member runs a newer version than the one asked for. Later,
      when a member does not come back within four minutes: the others stay as they
      are.

    Example:
      upgrade(hosts, struct(scope = "pg", pg_major = "17"), pg_version = "17.12")
    """
    ps = platforms(hosts, sorted(PACKAGES), "patroni")
    if pg_version and str(numbers(pg_version)[0]) != s.pg_major:
        fail("patroni: PostgreSQL %s is not a version of %s: a new major version needs pg_upgrade and a stop, which this module does not do" % (pg_version, s.pg_major))
    first = ready(s, hosts[0], len(hosts))
    before = {h.name: versions(s, h, ps[h.name]) for h in hosts}
    for name, v in before.items():
        for what, have, want in [("PostgreSQL", v.postgresql, pg_version), ("Patroni", v.patroni, patroni_version)]:
            if want and numbers(have) > numbers(want):
                fail("patroni: %s runs %s %s, newer than %s: a downgrade is refused" % (name, what, have, want))

    log.info("no backup is taken: that is another tool's work")
    changed = False
    old = _one(hosts, first)
    for h in [h for h in hosts if h.name != first]:
        changed = _renew(hosts, s, h, ps[h.name], pg_version, patroni_version) or changed

    # The leader hands over before its packages change, as those of Debian restart
    # Patroni themselves. Its version differs from the others' also when an earlier
    # run ended here.
    now = versions(s, [h for h in hosts if h.name != first][0], ps[[h for h in hosts if h.name != first][0].name])
    if changed or (now.postgresql, now.patroni) != (before[first].postgresql, before[first].patroni):
        if switchover(hosts, s, first):
            retry(lambda: ready(s, hosts[0], len(hosts)), attempts = 80, delay = "3s")
    _renew(hosts, s, old, ps[first], pg_version, patroni_version)

    after = {h.name: versions(s, h, ps[h.name]) for h in hosts}
    return {
        "leader": leader(s, hosts[0]),
        "versions": {n: "PostgreSQL %s, Patroni %s" % (v.postgresql, v.patroni) for n, v in after.items()},
    }

def _renew(hosts, s, h, p, pg_version, patroni_version):
    """Installs the versions on one member, and restarts it if it needs to.

    Args:
      hosts (list[host]): all the members.
      s (struct): the settings; scope and pg_major count.
      h (host): the member.
      p (struct): its platform.
      pg_version (string): of PostgreSQL; empty: the newest.
      patroni_version (string): of Patroni; empty: the newest.

    Returns:
      bool: whether it was, or in a simulation would be, renewed.

    Fails:
      When the cluster is not whole four minutes later, or the member still runs
      another version than the one installed.
    """
    changed = False
    for names, want in [(PACKAGES[p.family].postgresql, pg_version), (PACKAGES[p.family].patroni, patroni_version)]:
        names = [n % s.pg_major if "%s" in n else n for n in names]
        if want:
            changed = any([pkg.package(h, name = n, version = want, update_cache = True, _become = True, _timeout = "10m").changed for n in names]) or changed
        else:
            changed = pkg.package(h, names = names, state = "latest", update_cache = True, _become = True, _timeout = "10m").changed or changed
    # The packages may have restarted it, or be of a run that broke off.
    if changed:
        retry(lambda: ready(s, hosts[0], len(hosts)), attempts = 80, delay = "3s")
    v = versions(s, h, p)
    if changed or (v.postgresql, v.patroni) != (v.postgresql_installed, v.patroni_installed):
        if service.restart(h, name = "patroni", _become = True).skipped:
            return True
        retry(lambda: ready(s, hosts[0], len(hosts)), attempts = 80, delay = "3s")
        v = versions(s, h, p)
        if (v.postgresql, v.patroni) != (v.postgresql_installed, v.patroni_installed):
            fail("patroni: %s still runs PostgreSQL %s and Patroni %s, and has %s and %s" % (h.name, v.postgresql, v.patroni, v.postgresql_installed, v.patroni_installed))
        return True
    return False

def uninstall(hosts, s, etcd_hosts = [], data = False, confirm = ""):
    """Removes PostgreSQL, Patroni and their service from the hosts.

    The database, the certificates and the passwords stay, so that cluster() makes
    the same cluster of them again; with data they go too, for good. The standbys
    stop first and the leader last, so that nothing fails over.

    What other software may use stays: postgresql-common, python3-psycopg2, the
    libraries, and the account postgres.

    Args:
      hosts (list[host]): all the members.
      s (struct): the settings; scope and pg_major count.
      etcd_hosts (list[host]): where to remove etcd as well, with uninstall() of
        etcd/ops.star; empty: nowhere.
      data (bool): delete the database, the certificates and the passwords too, and
        what etcd holds.
      confirm (string): with data, the name of the cluster, scope.

    Fails:
      Before anything changes: with data, when confirm is not the name of the cluster,
      or a host runs a system that the module does not support.

    Example:
      uninstall(hosts, struct(scope = "pg", pg_major = "17"), etcd_hosts = hosts)
    """
    if data and confirm != s.scope:
        fail("patroni: this deletes the database of %s for good: give confirm = %r" % (s.scope, s.scope))
    ps = platforms(hosts, sorted(PACKAGES), "patroni")
    first = attempt(leader, s, hosts[0])
    leads = first.value if first.ok else ""
    for h in [h for h in hosts if h.name != leads] + [h for h in hosts if h.name == leads]:
        p = ps[h.name]
        removed(h, p, "patroni")
        wanted = PACKAGES[p.family]
        pkg.package(h, names = [n % s.pg_major for n in wanted.postgresql] + wanted.patroni, state = "absent", _become = True, _timeout = "10m")
        for path in REPOSITORY[p.family]:
            file.absent(h, path = path, _become = True)
        if data:
            file.absent(h, path = data_of(s, p), recurse = True, _become = "postgres")
            # Patroni writes the password of the replication user here.
            file.absent(h, path = LAYOUTS[p.family].data % s.pg_major + "/pgpass", _become = "postgres")
            file.absent(h, path = "/etc/patroni/%s.yml" % s.scope, _become = True)
            file.absent(h, path = TLS, recurse = True, _become = True)
    if etcd_hosts:
        etcd_uninstall(etcd_hosts, name = s.scope, data = data, confirm = confirm)
