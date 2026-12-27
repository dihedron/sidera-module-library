"""Looks after a cluster made by cluster.star.

status() says which member is active and how each one is, and changes nothing.
stop() takes one member out, any of them, and rejoin() brings it back. upgrade()
moves OpenBao to a newer release while clients go on, and uninstall() removes it,
and its data only if it is told to.

A member that starts is sealed. rejoin() and upgrade() unseal it with the key
shares they are given; without any they name the member in a warning, and wait for
half an hour until people have unsealed it.
"""

load("@op//file", "file")
load("@op//service", "service")
load("//openbao/cluster.star", "CACHE", "ETC", "FAMILIES", "HOME", "allowed", "opened", "program", "ready", "release", "restarted", "role", "unseal", seen_by = "status")
load("//platform/platform.star", "platforms", "removed")

REQUIRES = requires(sidera = "[0.18.0,)")

# What role() says of a member that serves.
WORKS = ["active", "standby"]

def _roles(hosts, port):
    """Asks each member how it is, all at the same time. By name, what role() says."""
    return dict(zip([h.name for h in hosts], join([spawn(role, h, port) for h in hosts])))

def _active(roles):
    """Gives the name of the active member, or None."""
    return ([n for n, r in roles.items() if r == "active"] or [None])[0]

def status(hosts, port = 8200):
    """Tells how the cluster is, and which member is active.

    It needs no token and no key share, and changes nothing.

    Args:
      hosts (list[host]): all the members.
      port (int): the port of the API.

    Returns:
      dict: "leader", the name of the active member, or None when the cluster serves
        nobody; and "members", from the name of each to "active", "standby", "sealed",
        "not in the cluster", or "no answer" for one that is stopped.

    Example:
      log.info(str(status(hosts)))
    """
    roles = _roles(hosts, port)
    return {"leader": _active(roles), "members": roles}

def stop(hosts, name, port = 8200):
    """Takes a member out of the cluster, until rejoin().

    The active member hands over as it stops, and a standby takes its place within
    seconds. The member does not start at boot. One that is stopped already stays so.

    Args:
      hosts (list[host]): all the members.
      name (string): the member to stop; "leader" is the active one.
      port (int): the port of the API.

    Returns:
      dict: "stopped", its name, and "leader", the active member now; in a simulation,
        the one before.

    Fails:
      When name is no member, no member is active and name is "leader", or less than a
      majority of the members would work without it; nothing is changed then.

    Example:
      stop(hosts, "bao2")
    """
    if name != "leader" and name not in [h.name for h in hosts]:
        fail("%s is not a member: want one of %s" % (name, ", ".join([h.name for h in hosts])))
    roles = _roles(hosts, port)
    leads = _active(roles)
    if name == "leader":
        name = leads or fail("openbao: no member is active now")
    left = [n for n, r in roles.items() if n != name and r in WORKS]
    # One that does not work takes nothing from the cluster.
    if roles[name] in WORKS and len(left) * 2 <= len(hosts):
        fail("openbao: without %s, %d of %d members would work, less than a majority: bring the others back first" % (name, len(left), len(hosts)))
    node = [h for h in hosts if h.name == name][0]
    r = service.service(node, name = "openbao", state = "stopped", enabled = False, _become = True)
    if leads != name or not is_known(r.out.active):  # simulate: it still runs
        return {"stopped": name, "leader": leads}
    others = [h for h in hosts if h.name != name]
    return {"stopped": name, "leader": retry(lambda: _another(others, port), attempts = 60, delay = "1s")}

def _another(hosts, port):
    """Gives the active member among hosts; it fails while there is none."""
    return _active(_roles(hosts, port)) or fail("openbao: no other member is active yet")

def rejoin(hosts, name, unseal_keys = [], port = 8200):
    """Brings a member back, and waits until it is unsealed.

    It copies what it missed from the others.

    Args:
      hosts (list[host]): all the members.
      name (string): the member to bring back. One that works stays as it is.
      unseal_keys (list[secret]): the key shares, at least as many as the threshold;
        empty: people unseal it.
      port (int): the port of the API.

    Returns:
      dict: what status() gives.

    Fails:
      When name is no member; nothing is changed then. When the server does not answer
      within a minute, or stays sealed.

    Example:
      rejoin(hosts, "bao2", [secret("env:K1"), secret("env:K2"), secret("env:K3")])
    """
    node = ([h for h in hosts if h.name == name] or [None])[0] or fail("%s is not a member: want one of %s" % (name, ", ".join([h.name for h in hosts])))
    r = service.service(node, name = "openbao", state = "started", enabled = True, _become = True)
    if not is_known(r.out.active):
        return status(hosts, port)  # simulate: it is still stopped
    retry(lambda: seen_by(node, port), attempts = 60, delay = "1s")
    opened(node, unseal_keys, port)
    return status(hosts, port)

def upgrade(hosts, version, unseal_keys = [], backup_taken = False, port = 8200):
    """Moves the cluster to a newer release, while clients go on.

    The standbys first, one after another, the active member last: it hands over as
    it stops. Each has to be unsealed, in a cluster that is whole, before the next
    begins. A run that broke off goes on where it was. When every member runs the
    release already, nothing restarts.

    Args:
      hosts (list[host]): all the members.
      version (string): the release to have, checked against its published checksums.
      unseal_keys (list[secret]): the key shares, at least as many as the threshold;
        empty: people unseal each member, and the function waits for them.
      backup_taken (bool): say that there is a backup, which this function does not
        take: an older release may not read what a newer one wrote.
      port (int): the port of the API.

    Returns:
      map[string, string]: by the name of the member, the release it runs.

    Fails:
      Before anything changes: without backup_taken, when the cluster is not whole, or
      a member runs a newer release. Later, when a member does not come back: the
      others stay as they are.

    Example:
      upgrade(hosts, "2.7.4", [secret("env:K1"), secret("env:K2"), secret("env:K3")], backup_taken = True)
    """
    ps = platforms(hosts, FAMILIES, "openbao")
    if unseal_keys:
        # the member at which a run broke off
        unseal(hosts, unseal_keys, port)
    active = ready(hosts, port)
    runs = {h.name: seen_by(h, port)["version"] for h in hosts}
    for h in hosts:
        allowed(h, runs[h.name], version)
    todo = [h for h in hosts if runs[h.name] != version]
    if not todo:
        return runs
    if not backup_taken:
        fail("openbao: an older release may not read what %s writes: take a backup (bao operator raft snapshot save), then say so with backup_taken" % version)
    archives = release(hosts, ps, version)
    for h in sorted(todo, key = lambda h: h.name == active):
        program(h, archives[h.name])
        restarted(h, hosts, unseal_keys, port)
    return {h.name: seen_by(h, port)["version"] for h in hosts}

def uninstall(hosts, name = "openbao", data = False, confirm = ""):
    """Removes OpenBao and its service from the hosts.

    The data, the settings, the certificates and the keys stay, so that cluster() and
    unseal() make the same cluster of them again, with the same key shares. With data
    they go too, for good. The account openbao stays.

    Args:
      hosts (list[host]): all the members.
      name (string): the name of the cluster, for confirm.
      data (bool): delete the data, the settings, the certificates and the keys too:
        every secret that the cluster keeps.
      confirm (string): with data, the name of the cluster.

    Fails:
      Before anything changes: with data, when confirm is not the name of the cluster,
      or a host runs a system that the module does not support.

    Example:
      uninstall(hosts)
    """
    if data and confirm != name:
        fail("openbao: this deletes every secret of %s for good: give confirm = %r" % (name, name))
    ps = platforms(hosts, FAMILIES, "openbao")
    join([spawn(_remove, h, ps[h.name], data) for h in hosts])

def _remove(h, p, data):
    """Removes OpenBao from one host."""
    # A program without the module's service is of a package, or somebody else's.
    if removed(h, p, "openbao") or file.stat(h, path = CACHE, _become = True).out.exists:
        file.absent(h, path = "/usr/local/bin/bao", _become = True)
    file.absent(h, path = CACHE, recurse = True, _become = True)
    if data:
        for d in [HOME, ETC]:
            file.absent(h, path = d, recurse = True, _become = True)
