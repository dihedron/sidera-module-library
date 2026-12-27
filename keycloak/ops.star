"""Looks after a Keycloak made by keycloak.star.

Any member of a cluster answers any client, so there is no leader. status() says
how each one is, and changes nothing. stop() takes one out, and rejoin() brings it
back. upgrade() installs a newer release, and uninstall() removes Keycloak, and its
embedded database only if it is told to. None of them needs a password.
"""

load("@op//cmd", "cmd")
load("@op//file", "file")
load("@op//service", "service")
load("//keycloak/keycloak.star", "CACHE", "ETC", "HOME", "JAVA", "OLD", "VERSION", "archive", "installed", "known_hash", "reaches", "ready")
load("//platform/platform.star", "numbers", "platforms", "removed")

REQUIRES = requires(sidera = "[0.18.0,)")

TOOLS = tools(required = ["grep", "tar"])

def status(hosts):
    """Tells how each host is.

    It asks each one on itself, and changes nothing.

    Args:
      hosts (list[host]): all the hosts, the stopped ones too.

    Returns:
      dict: "members", from the name of each host to "serves" or "no answer".

    Example:
      log.info(str(status(hosts)))
    """
    seen = join([spawn(lambda h: attempt(ready, h).ok, h) for h in hosts])
    return {"members": {h.name: "serves" if ok else "no answer" for h, ok in zip(hosts, seen)}}

def _place(hosts, name):
    """Finds a host by its name; it fails when there is none."""
    for h in hosts:
        if h.name == name:
            return h
    fail("%s is not a host of Keycloak: want one of %s" % (name, ", ".join([h.name for h in hosts])))

def _silent(hosts):
    """Gives the names of the hosts that do not serve."""
    return [n for n, m in status(hosts)["members"].items() if m != "serves"]

def stop(hosts, name):
    """Takes a member out of the cluster, until rejoin().

    The load balancer sends its clients to the others, where their sessions go on.
    Keycloak does not start at boot. A member that is stopped already stays so.

    Args:
      hosts (list[host]): all the members.
      name (string): the member to stop.

    Returns:
      dict: what status() gives.

    Fails:
      When name is no member, or no other one serves; nothing is changed then.

    Example:
      stop(hosts, "kc2")
    """
    h = _place(hosts, name)
    silent = _silent(hosts)
    if name not in silent and len(silent) == len(hosts) - 1:
        fail("keycloak: without %s nobody would serve" % name)
    service.service(h, name = "keycloak", state = "stopped", enabled = False, _become = True)
    return status(hosts)

def rejoin(hosts, name):
    """Brings a member back, and waits until it serves with the others.

    Args:
      hosts (list[host]): all the members.
      name (string): the member to bring back. One that serves stays as it is.

    Returns:
      dict: what status() gives.

    Fails:
      When name is no member; nothing is changed then. When it is not ready within
      three minutes, or cannot connect to a member that serves, or that one to it.

    Example:
      rejoin(hosts, "kc2")
    """
    h = _place(hosts, name)
    if _started(h):
        silent = _silent(hosts)
        for o in hosts:
            if o.name != name and o.name not in silent:
                reaches(h, o)
                reaches(o, h)
    return status(hosts)

def _started(h, delay = "2s"):
    """Starts a host and waits until it is ready; it returns False in a simulation."""
    r = service.service(h, name = "keycloak", state = "started", enabled = True, _become = True)
    if not is_known(r.out.active):
        return False
    retry(lambda: ready(h), attempts = 90, delay = delay)
    return True

def upgrade(hosts, version = VERSION, sha256 = "", backup_taken = False):
    """Moves Keycloak to a newer release.

    Within a minor release, such as from 26.8.3 to 26.8.4, one member is replaced
    after another, and clients go on with the others. Members of two minor releases
    must not run together: then all of them stop, the first one changes the tables of
    the database, and the others follow. Clients wait meanwhile.

    The embedded database, the providers and the themes stay. All else in
    /opt/keycloak is of the new release, conf too. A run that broke off goes on where
    it was. When every host has the release already, nothing restarts.

    Args:
      hosts (list[host]): one host, or all the members of the cluster.
      version (string): the release to have.
      sha256 (string): the hash of its archive, keycloak-VERSION.tar.gz; empty for a
        release that the module knows.
      backup_taken (bool): say that there is a backup of the database, which this
        function does not take: an older minor release cannot read what a newer one
        wrote. Needed for a new minor release.

    Returns:
      map[string, string]: by the name of the host, the release it has.

    Fails:
      Before anything changes: when a host has no Keycloak or a newer one, one does not
      serve, unless a run broke off, the hash is not known, or a new minor release comes
      without backup_taken. Later, when a host is not ready within three minutes, or
      the first one of a new minor release within nine: the next ones stay as they are.

    Example:
      upgrade(hosts, "26.8.4")
    """
    want = numbers(version)
    have = {h.name: installed(h) for h in hosts}
    if "" in have.values():
        fail("keycloak: not installed on every host: %s" % have)
    if [v for v in have.values() if numbers(v) > want]:
        fail("keycloak: %s is older than what is installed: %s" % (version, have))
    # an upgrade that broke off left its old directory, or a member on the new release
    left = [h.name for h in hosts if file.stat(h, path = OLD, _become = True).out.exists]
    todo = [h for h in hosts if have[h.name] != version or h.name in left]
    silent = _silent(hosts)
    if not todo and not silent:
        return have
    if silent and not left and version not in have.values():
        fail("keycloak: %s: no answer: bring it back first, with rejoin.star" % ", ".join(silent))
    minor = [v for v in have.values() if numbers(v)[:2] != want[:2]] != []
    if minor and not backup_taken:
        fail("keycloak: no older release can read the database after %s: take a backup of it, then say so with backup_taken" % version)
    sha256 = sha256 or known_hash(version)
    # before anything stops, as it takes the longest
    paths = dict(zip([h.name for h in todo], join([spawn(archive, h, version, sha256) for h in todo])))
    if minor:
        join([spawn(_stopped, h) for h in todo])
    for i, h in enumerate(hosts):
        if h.name in paths:
            _stopped(h)
            cmd.ensure(h, src = "keycloak/scripts/release.sh", args = [version, paths[h.name]], _become = True, _timeout = "5m")
        _started(h, delay = "6s" if minor and i == 0 else "2s")
    return {h.name: installed(h) for h in hosts}

def _stopped(h):
    """Stops Keycloak on a host; it starts at boot still."""
    service.service(h, name = "keycloak", state = "stopped", _become = True)

def uninstall(hosts, name = "keycloak", data = False, confirm = ""):
    """Removes Keycloak and its service from the hosts.

    The embedded database, the providers, the themes, the settings and the
    certificates stay, so that keycloak() makes the same one of them again; give it the
    same release. With data they go too, for good. A PostgreSQL database is never
    touched, and neither are Java and the account keycloak.

    Args:
      hosts (list[host]): one host, or all the members of the cluster.
      name (string): the name of the installation, for confirm.
      data (bool): delete the embedded database, the settings, the certificates and the
        keys too.
      confirm (string): with data, the name of the installation.

    Fails:
      Before anything changes: with data, when confirm is not the name, or a host runs
      a system that the module does not support. When an upgrade broke off on a host.

    Example:
      uninstall(hosts)
    """
    if data and confirm != name:
        fail("keycloak: this deletes the embedded database and the settings of %s for good: give confirm = %r" % (name, name))
    ps = platforms(hosts, sorted(JAVA), "keycloak")
    left = [h.name for h in hosts if file.stat(h, path = OLD, _become = True).out.exists]
    if left and not data:
        # the database may be in there
        fail("keycloak: an upgrade broke off on %s: run upgrade.star again first" % ", ".join(left))
    join([spawn(_remove, h, ps[h.name], data) for h in hosts])

def _remove(h, p, data):
    """Removes Keycloak from one host."""
    removed(h, p, "keycloak")
    file.absent(h, path = CACHE, recurse = True, _become = True)
    if data:
        for path in [HOME, OLD, HOME + ".new", ETC]:
            file.absent(h, path = path, recurse = True, _become = True)
        return
    if not file.stat(h, path = HOME, _become = True).out.exists:
        return
    # as the account that owns the directory
    for f in ["bin", "conf", "lib", "LICENSE.txt", "README.md", "version.txt"]:
        file.absent(h, path = HOME + "/" + f, recurse = True, _become = "keycloak")
