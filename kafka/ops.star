"""Looks after a cluster made by cluster.star.

status() says how each member is and which one is the active controller, and
changes nothing. stop() takes one member out, any of them, and rejoin() brings
it back. upgrade() moves Kafka to a newer release while clients go on, and
uninstall() removes it, and its records only if it is told to.

The functions take hosts, all the members of the cluster, the stopped ones too,
in the order that cluster() had: it gives the members their node IDs.
"""

load("@op//cmd", "cmd")
load("@op//file", "file")
load("@op//service", "service")
load("//kafka/cluster.star", "CACHE", "DATA", "ETC", "HOME", "PACKAGES", "allowed", "installed", "ready", "release", "settings", seen_by = "status")
load("//platform/platform.star", "platforms", "removed")

REQUIRES = requires(sidera = "[0.18.0,)")

TOOLS = tools(optional = ["kafka-features.sh", "ps", "tr"])

# How far a controller may be behind the active one, in milliseconds.
LATE = 5000

def _place(hosts, name):
    """Finds the place of a member in hosts, by its name; it fails when there is none."""
    for i, h in enumerate(hosts):
        if h.name == name:
            return i
    fail("%s is not a member: want one of %s" % (name, ", ".join([h.name for h in hosts])))

def _seen(hosts, port):
    """Asks one member after another how the cluster is.

    Args:
      hosts (list[host]): the members.
      port (int): the port of the brokers.

    Returns:
      optional[struct]: what status() of cluster.star gives; None when nobody answers.
    """
    for h in hosts:
        got = attempt(seen_by, h, port)
        if got.ok:
            return got.value
        log.debug("no answer from " + h.name, error = str(got.error))
    return None

def _missing(st, i):
    """Tells what a member lacks: its place in hosts is i. Empty if it works."""
    out = []
    if st.controllers[st.leader] - st.controllers.get(i + 1, 0) > LATE:
        out.append("controller")
    if i + 1 not in st.brokers:
        out.append("broker")
    return out

def status(hosts, port = 9092):
    """Says which member is the active controller, and how each of them is.

    It changes nothing, and needs one host only that answers.

    Args:
      hosts (list[host]): all the members, in the order that cluster() had.
      port (int): the port of the brokers.

    Returns:
      dict: "leader", the name of the active controller, or None; "members", from the
        name of each to "active controller", "in the cluster", "stopped", or
        "without its controller" or "without its broker" for one that starts or fails;
        and "lagging", how many partitions lack a replica. When less than a majority
        runs nobody answers, and each is "unknown".

    Example:
      log.info(str(status(hosts)))
    """
    st = _seen(hosts, port)
    if st == None:
        log.warn("the cluster does not answer: a majority of its members must run")
        return {"leader": None, "members": {h.name: "unknown" for h in hosts}, "lagging": None}
    members = {}
    for i, h in enumerate(hosts):
        lacks = _missing(st, i)
        if len(lacks) == 2:
            members[h.name] = "stopped"
        elif lacks:
            members[h.name] = "without its " + lacks[0]
        else:
            members[h.name] = "active controller" if st.leader == i + 1 else "in the cluster"
    return {"leader": hosts[st.leader - 1].name, "members": members, "lagging": len(st.lagging)}

def stop(hosts, name, port = 9092):
    """Takes a member out of the cluster, until rejoin().

    Kafka hands over in order before it ends: the leaders of its partitions, and the
    active controller if it is that one. The member does not start at boot. One that
    is stopped already stays so.

    Args:
      hosts (list[host]): all the members, in the order that cluster() had.
      name (string): the member to stop; "leader" is the active controller.
      port (int): the port of the brokers.

    Returns:
      dict: "stopped", its name, and "leader", the active controller now; in a
        simulation, the one before.

    Fails:
      When name is no member, the cluster does not answer, another member is out, or a
      partition lacks a replica, as producers could not write to some partitions then;
      nothing is changed.

    Example:
      stop(hosts, "k2")
    """
    if name != "leader":
        _place(hosts, name)  # before it asks the cluster
    st = _seen(hosts, port)
    if st == None:
        fail("kafka: the cluster does not answer: %s stays as it is" % name)
    if name == "leader":
        name = hosts[st.leader - 1].name
    i = _place(hosts, name)
    # One that is out takes nothing more from the cluster.
    if len(_missing(st, i)) < 2:
        out = [h.name for n, h in enumerate(hosts) if n != i and _missing(st, n)]
        if out:
            fail("kafka: %s is out already: bring it back first" % ", ".join(out))
        if st.lagging:
            fail("kafka: %d partitions lack a replica, such as %s: wait until they have it" % (len(st.lagging), st.lagging[0]))
    r = service.service(hosts[i], name = "kafka", state = "stopped", enabled = False, _become = True)
    if not r.changed or not is_known(r.out.active):  # simulate: it still runs
        return {"stopped": name, "leader": hosts[st.leader - 1].name}
    return {"stopped": name, "leader": retry(lambda: _without(hosts, i, port), attempts = 60, delay = "2s")}

def _without(hosts, i, port):
    """Gives the active controller, once it is not the member at i; it fails before."""
    st = _seen([h for n, h in enumerate(hosts) if n != i], port)
    if st == None or st.leader == i + 1:
        fail("kafka: no other member is the active controller yet")
    return hosts[st.leader - 1].name

def rejoin(hosts, name, port = 9092):
    """Brings a member back, and waits until it has caught up.

    It copies what it missed from the others, however long it was out.

    Args:
      hosts (list[host]): all the members, in the order that cluster() had.
      name (string): the member to bring back. One that runs already stays as it is.
      port (int): the port of the brokers.

    Returns:
      dict: what status() gives.

    Fails:
      When name is no member; nothing is changed then. When it does not work after
      three minutes, or lacks records after ten; it goes on copying then.

    Example:
      rejoin(hosts, "k2")
    """
    i = _place(hosts, name)
    r = service.service(hosts[i], name = "kafka", state = "started", enabled = True, _become = True)
    if not is_known(r.out.active):
        return status(hosts, port)  # simulate: it is still stopped
    st = retry(lambda: _works(hosts, i, port), attempts = 60, delay = "3s")
    # With another one out, partitions lack its replicas whatever this one does.
    if not [n for n in range(len(hosts)) if _missing(st, n)]:
        retry(lambda: ready(hosts, port), attempts = 100, delay = "6s")
    return status(hosts, port)

def _works(hosts, i, port):
    """Fails unless the member at i takes part; gives the state of the cluster.

    It asks the member itself: the others count one that crashed as serving for some
    seconds more.
    """
    st = seen_by(hosts[i], port)
    if _missing(st, i):
        fail("kafka: %s is still without its %s" % (hosts[i].name, " and its ".join(_missing(st, i))))
    return st

def upgrade(hosts, version, sha256 = "", mirror = "https://downloads.apache.org/kafka", finalize = False, port = 9092):
    """Moves the cluster to a newer release, while clients go on.

    One member at a time, the active controller last, and the next only when the
    cluster is whole again. A run that broke off goes on where it was.

    The cluster goes on writing its metadata as the old release did, so that the old
    one could still read them. finalize ends that: do it when the new release has
    proved itself.

    Args:
      hosts (list[host]): all the members, in the order that cluster() had.
      version (string): the release to have.
      sha256 (string): the hash of its archive; empty for a release that the module
        knows.
      mirror (string): the address of the archive, as for settings().
      finalize (bool): let the cluster use what the new release brought. There is no
        way back.
      port (int): the port of the brokers.

    Returns:
      map[string, string]: by the name of the member, the release it has.

    Fails:
      Before anything changes: when the cluster is not whole, or a member has a newer
      release. Later, when a member does not come back within three minutes: the
      others stay as they are.

    Example:
      upgrade(hosts, "4.4.0")
    """
    s = settings(version = version, sha256 = sha256, mirror = mirror)
    ps = platforms(hosts, sorted(PACKAGES), "kafka")
    whole = lambda: ready(hosts, port)
    last = whole()
    for h in hosts:
        allowed(h, installed(h), version)
    for h in [h for h in hosts if h.name != last] + [h for h in hosts if h.name == last]:
        changed = release(h, ps[h.name], s)
        # One that runs another release than it has is of a run that broke off.
        if not changed and _runs(h) == installed(h):
            continue
        if not service.restart(h, name = "kafka", _become = True).skipped:
            retry(whole, attempts = 60, delay = "3s")
    if finalize:
        cmd.ensure(hosts[0], src = "kafka/scripts/features.sh", args = ["%s:%d" % (hosts[0].address, port), version], _become = "kafka")
    return {h.name: installed(h) for h in hosts}

def _runs(h):
    """Tells which release the running Kafka of a host is of; empty if it does not run."""
    return cmd.query(h, src = "kafka/scripts/running.sh", _become = True).out.stdout.strip()

def uninstall(hosts, name = "kafka", data = False, confirm = ""):
    """Removes Kafka and its service from the hosts.

    The records, the settings, the certificates and the keys stay, so that cluster()
    makes the same cluster of them again; with data they go too, for good. Java, bash
    and the account kafka stay.

    The members stop one after another. The last ones, without a majority, cannot
    hand over what they lead, and the system ends them after a minute and a half; no
    record is lost by that.

    Args:
      hosts (list[host]): all the members.
      name (string): the name of the cluster, for confirm.
      data (bool): delete the records, the settings, the certificates and the keys
        too.
      confirm (string): with data, the name of the cluster.

    Fails:
      Before anything changes: with data, when confirm is not the name of the cluster,
      or a host runs a system that the module does not support.

    Example:
      uninstall(hosts, name = "orders")
    """
    if data and confirm != name:
        fail("kafka: this deletes the records of %s for good: give confirm = %r" % (name, name))
    ps = platforms(hosts, sorted(PACKAGES), "kafka")
    # A majority stays until the others have handed over; the rest stops together.
    first = (len(hosts) - 1) // 2
    for h in hosts[:first]:
        removed(h, ps[h.name], "kafka")
    join([spawn(removed, h, ps[h.name], "kafka") for h in hosts[first:]])
    join([spawn(_remove, h, data) for h in hosts])

def _remove(h, data):
    """Removes the files of Kafka from a host on which it is stopped."""
    file.absent(h, path = HOME, _become = True)
    # Those of earlier releases too.
    for d in cmd.query(h, src = "kafka/scripts/releases.sh").out.stdout.split():
        file.absent(h, path = d, recurse = True, _become = True)
    file.absent(h, path = CACHE, recurse = True, _become = True)
    if data:
        for d in [DATA, ETC]:
            file.absent(h, path = d, recurse = True, _become = True)
