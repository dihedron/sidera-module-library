"""Looks after a Patroni cluster whose members are machines of lxd-nodes:
status() says how each one is, stop_leader() makes the cluster fail over, and
restart() takes a member down and back. The members have the same names in the
fleet and in LXD.

lx is what connect() of lxd-nodes returns, hosts the members, and s the
settings of the cluster, of which only scope counts here.
"""

load("//lxd-nodes/nodes.star", "power", "states")
load("//patroni/cluster.star", "leader", "members", "ready")
load("//patroni/drill.star", "another")

REQUIRES = requires(sidera = "[0.14.0,)")

def _machines(lx, hosts):
    """The state of each member's machine, and the members whose machine runs."""
    there = states(lx)
    missing = [h.name for h in hosts if h.name not in there]
    if not hosts or missing:
        fail("no machine of lxd-nodes in the project %s for: %s" % (lx.project, ", ".join(missing) or "no host"))
    return there, [h for h in hosts if there[h.name] == "Running"]

def _spare(up, hosts):
    """Fails unless a majority runs without one more member."""
    if (len(up) - 1) * 2 <= len(hosts):
        fail("%d of %d members run: without one more the cluster loses its majority; start the others first" % (len(up), len(hosts)))

def status(lx, hosts, s):
    """The state of each member's machine, and the member's role and state."""
    there, up = _machines(lx, hosts)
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
    """Cuts the power of the leader; returns it, and the member that leads next."""
    _, up = _machines(lx, hosts)
    _spare(up, hosts)
    old = leader(s, up[0])
    if not power(lx, old, "stopped"):
        return {"stopped": old, "leader": "simulated"}
    h = [h for h in up if h.name != old][0]
    return {"stopped": old, "leader": retry(lambda: another(s, h, old), attempts = 60, delay = "2s")}

def restart(lx, hosts, s, name):
    """Starts a member, stopping it first if it runs, and waits for the cluster.
    Returns the leader, or None while others are down."""
    if name not in [h.name for h in hosts]:
        fail("%s is not a member: want one of %s" % (name, ", ".join([h.name for h in hosts])))
    _, up = _machines(lx, hosts)
    if name in [h.name for h in up]:
        _spare(up, hosts)
    down = [h.name for h in hosts if h.name != name and h not in up]
    known = power(lx, name, "stopped")
    if not power(lx, name, "running") or not known:
        return "simulated"
    if down:
        log.warn("still down: " + ", ".join(down))
        return None
    return retry(lambda: ready(s, hosts[0], len(hosts)), attempts = 80, delay = "3s")
