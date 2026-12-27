"""Looks after a Patroni cluster whose members are machines of lxd-nodes.

Start with status(), which changes nothing. stop_leader() makes the cluster
fail over, and restart() takes a member down and back. No function lets the
cluster lose its majority: each refuses first, and changes nothing.

The members have the same names in the fleet and in LXD. The functions take the
same three values: lx, the LXD project, from connect() of lxd-nodes; hosts, all
the members of the cluster; and s, its settings, of which only scope counts
here.
"""

load("//lxd-nodes/nodes.star", "power", "states")
load("//patroni/cluster.star", "leader", "members", "ready")
load("//patroni/drill.star", "another")

REQUIRES = requires(sidera = "[0.14.0,)")

def _machines(lx, hosts):
    """Reads from LXD how the machine of each member is.

    Args:
      lx (endpoint): the LXD project, from connect() of lxd-nodes.
      hosts (list[host]): the members of the cluster.

    Returns:
      tuple: a dictionary from each machine of the project to its state, such as
      "Running" or "Stopped", and the list of the hosts whose machine runs.

    Fails:
      When a member has no machine of lxd-nodes in the project, or hosts is empty.
    """
    there = states(lx)
    missing = [h.name for h in hosts if h.name not in there]
    if not hosts or missing:
        fail("no machine of lxd-nodes in the project %s for: %s" % (lx.project, ", ".join(missing) or "no host"))
    return there, [h for h in hosts if there[h.name] == "Running"]

def _spare(up, hosts):
    """Fails if stopping one more member would leave less than a majority.

    Args:
      up (list[host]): the members whose machine runs.
      hosts (list[host]): all the members.
    """
    if (len(up) - 1) * 2 <= len(hosts):
        fail("%d of %d members run: without one more the cluster loses its majority; start the others first" % (len(up), len(hosts)))

def status(lx, hosts, s):
    """Says how each member is: its machine, and its place in the cluster.

    It changes nothing. When the cluster does not answer, because less than a
    majority runs, it warns, and still gives the state of the machines.

    Args:
      lx (endpoint): the LXD project, from connect() of lxd-nodes.
      hosts (list[host]): all the members of the cluster.
      s (struct): the settings of the cluster; only scope, its name, counts.

    Returns:
      dict: from the name of each member to a text such as "Running: Leader,
      running", or "Stopped: role unknown" when the cluster does not list it.

    Fails:
      When a member has no machine of lxd-nodes in the project.

    Example:
      status(connect(struct(project = "shop")), members, struct(scope = "pg"))
    """
    there, up = _machines(lx, hosts)
    # Any member that runs can list the whole cluster, so the first that
    # answers is enough; one that has just started may not answer yet.
    roles = {}
    for h in up:
        seen = attempt(members, s, h)
        if seen.ok:
            roles = {m["Member"]: "%s, %s" % (m["Role"], m["State"]) for m in seen.value}
            break
    if not roles:
        log.warn("the cluster does not answer: a majority of its members must run")
    return {h.name: "%s: %s" % (there[h.name], roles.get(h.name, "role unknown")) for h in hosts}

def stop_leader(lx, hosts, s):
    """Cuts the power of the leader, so that another member takes over.

    The machine is stopped as if its power was cut: this is a drill of a
    failure, not a clean switchover. Clients lose their connections. The
    function then waits, up to two minutes, until another member leads. The
    machine stays stopped: restart() starts it again.

    Args:
      lx (endpoint): the LXD project, from connect() of lxd-nodes.
      hosts (list[host]): all the members of the cluster, the stopped ones too.
      s (struct): the settings of the cluster; only scope, its name, counts.

    Returns:
      dict: "stopped", the name of the member that led, and "leader", the one
      that leads now, or "simulated" in a simulation.

    Fails:
      When the cluster would lose its majority, or has no leader; nothing is
      changed. When no other member leads after two minutes; the machine stays
      stopped.

    Example:
      stop_leader(connect(struct(project = "shop")), members, struct(scope = "pg"))
    """
    _, up = _machines(lx, hosts)
    _spare(up, hosts)
    old = leader(s, up[0])

    # Stops the leader's machine through LXD, without asking its system: Patroni
    # cannot hand the lead over, and the others must notice that it is gone.
    if not power(lx, old, "stopped"):
        return {"stopped": old, "leader": "simulated"}

    # Asks a member that still runs until it names another leader. That takes as
    # long as the leader's lease in etcd lasts.
    h = [h for h in up if h.name != old][0]
    return {"stopped": old, "leader": retry(lambda: another(s, h, old), attempts = 60, delay = "2s")}

def restart(lx, hosts, s, name):
    """Starts a member, stopping it first if it runs, and waits for the cluster.

    It repairs too: a member that is down is started, also when the cluster has
    lost its majority. With more than one down, start them one after the other;
    the last call waits for the whole cluster.

    Args:
      lx (endpoint): the LXD project, from connect() of lxd-nodes.
      hosts (list[host]): all the members of the cluster, the stopped ones too.
      s (struct): the settings of the cluster; only scope, its name, counts.
      name (string): the member to restart, one of hosts.

    Returns:
      string: the name of the leader, once every member runs and follows it;
      None, with a warning, while other members are down; "simulated" in a
      simulation.

    Fails:
      When name is no member, or runs and the cluster would lose its majority
      without it; nothing is changed. When the cluster is not whole four minutes
      after the machine started.

    Example:
      restart(connect(struct(project = "shop")), members, struct(scope = "pg"), "pg1")
    """
    if name not in [h.name for h in hosts]:
        fail("%s is not a member: want one of %s" % (name, ", ".join([h.name for h in hosts])))
    _, up = _machines(lx, hosts)

    # A member that is down already takes nothing from the majority.
    if name in [h.name for h in up]:
        _spare(up, hosts)
    down = [h.name for h in hosts if h.name != name and h not in up]

    # Cuts the power, which changes nothing if the machine is stopped, then
    # starts it and waits for LXD's agent in it. Patroni starts with the system.
    known = power(lx, name, "stopped")
    if not power(lx, name, "running") or not known:
        return "simulated"

    # The cluster cannot be whole while others are down: do not wait for it.
    if down:
        log.warn("still down: " + ", ".join(down))
        return None

    # Waits until there is one leader and all the others stream from it.
    return retry(lambda: ready(s, hosts[0], len(hosts)), attempts = 80, delay = "3s")
