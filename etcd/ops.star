"""Upgrades and removes a cluster made by cluster.star.

upgrade() moves etcd to a newer version while its clients go on, and uninstall()
removes it, and its data only if it is told to. Both take hosts, all the members
of the cluster.
"""

load("@op//cmd", "cmd")
load("@op//file", "file")
load("@op//pkg", "pkg")
load("@op//service", "service")
load("//etcd/cluster.star", "CACHE", "DATA", "FAMILIES", "TLS", "allowed", "etcdctl", "healthy", "installed", "leader", "releases", "software")
load("//platform/platform.star", "numbers", "platforms", "removed")

REQUIRES = requires(sidera = "[0.13.0,)")

TOOLS = tools(provides = provides(packages = ["coreos-etcd*"]))

def running_version(h):
    """Asks a member which version it runs, which may not be the one installed.

    Args:
      h (host): the member.

    Returns:
      string: the version, such as "3.6.5".

    Fails:
      When the member does not answer.

    Example:
      log.info(running_version(h))
    """
    return json.decode(etcdctl([h], h, ["endpoint", "status", "-w", "json"]))[0]["Status"]["version"]

def upgrade(hosts, version, backup_taken = False):
    """Moves the cluster to a newer version, while clients go on.

    One member at a time, the leader last, and the next only when every member
    answers again. A run that broke off goes on where it was. A cluster of one
    member stops for a moment.

    Args:
      hosts (list[host]): all the members.
      version (string): the release to have, at most one minor version ahead. A
        FreeBSD host has the package of the same minor version.
      backup_taken (bool): for a new minor version, whose data an older etcd may not
        open: say that there is a backup. This function takes none.

    Returns:
      map[string, string]: by the name of the member, the version it runs.

    Fails:
      Before anything changes: when a member does not answer, or runs a newer version
      or one that is too old; for a new minor version without backup_taken; when
      there is no such release. Later, when a member does not come back within two
      minutes: the others stay as they are.

    Example:
      upgrade(hosts, "3.6.18")
    """
    ps = platforms(hosts, FAMILIES, "etcd")
    healthy(hosts)
    before = {h.name: running_version(h) for h in hosts}
    for h in hosts:
        allowed(h, ps[h.name], before[h.name], version)
        if numbers(before[h.name])[:2] != numbers(version)[:2] and not backup_taken:
            fail("etcd: from %s to %s, the data may not open with the old version again: take a backup (etcdctl snapshot save), and give backup_taken = true" % (before[h.name], version))
    archives = releases(hosts, ps, version)
    last = leader(hosts)
    for h in [h for h in hosts if h.name != last] + [h for h in hosts if h.name == last]:
        changed = software(h, version, archives[h.name])
        want = installed(h)
        # One that has the programs and still runs the old ones is of a run that broke off.
        if not changed and before[h.name] == want:
            continue
        if service.restart(h, name = "etcd", _become = True).skipped:
            continue
        retry(lambda: _back(hosts, h, want), attempts = 60, delay = "2s")
    return {h.name: running_version(h) for h in hosts}

def _back(hosts, h, want):
    """Fails unless every member answers, and h runs the version want."""
    healthy(hosts)
    have = running_version(h)
    if have != want:
        fail("etcd: %s runs %s, and has %s installed" % (h.name, have, want))

def uninstall(hosts, name = "etcd", data = False, confirm = ""):
    """Removes etcd and its service from the hosts.

    The data, the certificates and the keys stay, so that cluster() makes the same
    cluster of them again; with data they go too, for good. The account etcd stays,
    as it owns them.

    Args:
      hosts (list[host]): all the members.
      name (string): the name of the cluster, which its data are kept under.
      data (bool): delete the data, the certificates and the keys too.
      confirm (string): with data, the name of the cluster.

    Fails:
      Before anything changes: with data, when confirm is not the name of the cluster,
      or a host runs a system that the module does not support.

    Example:
      uninstall(hosts, name = "pg")
    """
    if data and confirm != name:
        fail("etcd: this deletes the data of %s for good: give confirm = %r" % (name, name))
    ps = platforms(hosts, FAMILIES, "etcd")
    join([spawn(_remove, h, ps[h.name], name, data) for h in hosts])

def _remove(h, p, name, data):
    """Removes etcd from one host, as uninstall() says."""
    have = installed(h)
    removed(h, p, "etcd")
    if p.family == "freebsd":
        if have:
            pkg.package(h, name = "coreos-etcd" + "".join(have.split(".")[:2]), state = "absent", _become = True)
    else:
        for t in ["etcd", "etcdctl", "etcdutl"]:
            file.absent(h, path = "/usr/local/bin/" + t, _become = True)
        # Those of earlier versions too.
        for opt in cmd.query(h, src = "etcd/scripts/releases.sh").out.stdout.split():
            file.absent(h, path = opt, recurse = True, _become = True)
        file.absent(h, path = CACHE, recurse = True, _become = True)
    if data:
        # as the account that owns the directory above it
        file.absent(h, path = DATA + "/" + name, recurse = True, _become = "etcd")
        file.absent(h, path = TLS, recurse = True, _become = True)
