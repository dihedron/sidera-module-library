"""Updates of the operating system, and the restart that some of them need.

They are for Debian, Ubuntu, Enterprise Linux and Alpine. Nothing is removed that the
course does not name, held packages stay, and a host restarts only for a reason.

  done = apply(h, security = True)
  restart(h)
"""

load("@op//cmd", "cmd")
load("@op//system", "system")

REQUIRES = requires(sidera = "[0.18.0,)")

TOOLS = tools(
    # of the package manager of each system, of its services, and to look at processes
    optional = [
        "apk", "apt-cache", "apt-get", "apt-mark", "dnf", "dpkg", "dpkg-query", "find", "getconf", "grep", "journalctl", "rc-service",
        "rpm", "sleep", "sort", "stat", "systemctl", "systemd-detect-virt", "systemd-run", "tail", "tr", "uname",
    ],
)

# The services that restart() leaves alone: the bus and the logins of systemd do not
# survive it well, and the others hold the sessions of people. A name stands for all
# its instances too, such as getty@tty1.
KEPT = ["dbus", "dbus-broker", "display-manager", "gdm", "getty", "lightdm", "sddm", "serial-getty", "systemd-logind", "user"]

def _names(what, names):
    """The names of packages as one argument of a script, checked."""
    for name in names:
        if not re.match(r"[A-Za-z0-9][A-Za-z0-9+._:-]*$", name):
            fail("%s: %r is not the name of a package" % (what, name))
    return " ".join(names)

def _manager(h):
    """The package manager of a host: apt, dnf or apk."""
    name = cmd.query(h, script = "for i in apt-get dnf apk; do if sr_have $i; then echo $i; exit; fi; done").out.stdout.strip()
    if not name:
        fail("%s: updates are for hosts with apt, dnf or apk" % h.name)
    return name

def _look(h, manager, args):
    """Lets the script of a package manager tell its plan.

    Each file is named in a call of its own, so that preflight can read what they run."""
    if manager == "apk":
        return cmd.query(h, src = "updates/scripts/apk.sh", args = args, _become = True, _timeout = "10m")
    if manager == "dnf":
        return cmd.query(h, src = "updates/scripts/dnf.sh", args = args, _become = True, _timeout = "10m")
    return cmd.query(h, src = "updates/scripts/apt.sh", args = args, _become = True, _timeout = "10m")

def _install(h, manager, args, timeout):
    """Lets the script of a package manager install the updates."""
    if manager == "apk":
        return cmd.sh(h, src = "updates/scripts/apk.sh", args = args, _become = True, _timeout = timeout)
    if manager == "dnf":
        return cmd.sh(h, src = "updates/scripts/dnf.sh", args = args, _become = True, _timeout = timeout)
    return cmd.sh(h, src = "updates/scripts/apt.sh", args = args, _become = True, _timeout = timeout)

def _plan(h, manager, security, exclude, removals):
    """What the package manager would do.

    That is a struct with the lists updates, new and removes, and whether an earlier
    run was cut off (repair)."""
    if security and manager == "apk":
        fail("%s: the repositories of Alpine do not say which updates are for security" % h.name)
    args = ["plan", "yes" if security else "", exclude, removals]
    lines = [l.split() for l in _look(h, manager, args).out.stdout.split("\n") if l]
    safe = {l[1]: True for l in lines if l[0] == "security"}
    return struct(
        updates = [
            struct(name = l[1], old = l[2], new = l[3], security = l[1] in safe, held = l[0] == "held")
            for l in lines
            if l[0] in ["update", "held"]
        ],
        new = [l[1] for l in lines if l[0] == "new"],
        removes = [l[1] for l in lines if l[0] == "remove"],
        repair = ["repair"] in lines,
    )

def pending(h, security = False):
    """Lists the packages of a host that have a newer version.

    It asks the repositories first, and changes no package. Packages that stay are in
    the list too, as an update that waits is easily forgotten: those on hold, and those
    that the package manager keeps back.

    Args:
      h (host): the host.
      security (bool): only those for security. Not on Alpine, whose repositories do
        not say which they are. Those of third parties seldom say it either.

    Returns:
      list[struct]: for each its name, the old and the new version, and whether it is
        for security and whether it stays (name, old, new, security, held).

    Fails:
      When a repository does not answer, rather than say that there is nothing.

    Example:
      waiting = [p.name for p in pending(h, security = True) if p.held]
    """
    return _plan(h, _manager(h), security, "", "").updates

def apply(h, security = False, exclude = [], removals = [], timeout = "1h"):
    """Installs the newer versions of all packages of a host.

    Held packages stay as they are, and so do configuration files that somebody
    changed. Services are not restarted, but for those that a package restarts itself:
    call restart() afterwards. With systemd an update that has begun goes on when the
    run is cancelled or loses its connection, as one that stops halfway is worse; the
    next call waits for its end.

    Args:
      h (host): the host.
      security (bool): only updates for security. Not on Alpine.
      exclude (list[string]): packages that stay as they are, this time.
      removals (list[string]): packages that may be removed, if the others need it.
      timeout (duration): how long it may take.

    Returns:
      list[struct]: what was updated, or would be in a simulation: name, old, new and
        security, as in pending().

    Fails:
      When a repository does not answer. When a package would be removed that removals
      does not name, before anything changes; apt keeps back what needs that
      instead. With exit_code when the package manager fails; its last words are in
      the error.

    Example:
      done = apply(h, security = True, exclude = ["postgresql-17"])
    """
    manager = _manager(h)
    stays, may_go = _names("exclude", exclude), _names("removals", removals)
    plan = _plan(h, manager, security, stays, may_go)
    others = [r for r in plan.removes if r not in removals]
    if others:
        fail("%s: the update would remove %s: name them in removals if they may go, or keep back with exclude what needs it" % (h.name, ", ".join(others)))
    updates = [u for u in plan.updates if not u.held]
    if not updates and not plan.new and not plan.repair:
        return []
    log.info("%s: %d updates, %d packages more, %d less" % (h.name, len(updates), len(plan.new), len(plan.removes)))
    left = _install(h, manager, ["install", "yes" if security else "", stays, may_go], timeout).out
    files = left.stdout.split() if is_known(left) and is_known(left.stdout) else []
    if files:
        log.warn("%s: packages left new configuration files beside those that somebody changed: %s" % (h.name, ", ".join(files)))
    return updates

def restart_reasons(h):
    """Tells why a host should restart.

    The reasons are the same on all systems: a newer kernel is installed than the one
    that runs, a package that only a restart renews was updated since the host started
    (the C library, systemd, D-Bus, firmware), or the system itself says so.

    Args:
      h (host): the host.

    Returns:
      list[string]: the reasons, in words; empty if it need not.

    Example:
      if restart_reasons(h):
          log.warn("%s has to restart" % h.name)
    """
    return [l for l in cmd.query(h, src = "updates/scripts/reasons.sh", _become = True).out.stdout.split("\n") if l]

def stale(h):
    """Lists the services that still run with files which an update replaced.

    They have the faults that the update corrects until they restart.

    Args:
      h (host): the host.

    Returns:
      list[string]: their names.

    Example:
      old = stale(h)
    """
    return cmd.query(h, src = "updates/scripts/stale.sh", _become = True).out.stdout.split()

def restart(h, services = True, timeout = "10m"):
    """Restarts a host if there is a reason, or else the services that need it.

    It returns when sidera can log in again; wait_for() then waits for a service. In a
    simulation it goes by what is there now, as nobody knows yet what an update brings.

    Args:
      h (host): the host.
      services (bool): restart the services that stale() lists, if the host itself need
        not restart. Those in KEPT are only named in the log.
      timeout (duration): how long the host may take to come back.

    Returns:
      string: what restarted: "host", "services", or "" for nothing.

    Fails:
      With timeout when the host does not come back, and when a service does not start.

    Example:
      restart(h)
      wait_for(h, condition = "port", port = 443)
    """
    reasons = restart_reasons(h)
    if reasons:
        log.info("%s restarts: %s" % (h.name, "; ".join(reasons)))
        system.reboot(h, timeout = timeout, _become = True)
        return "host"
    old = stale(h) if services else []
    kept = [s for s in old if s.partition("@")[0] in KEPT]
    if kept:
        log.warn("%s: these run with old files until the host restarts: %s" % (h.name, ", ".join(kept)))
    names = [s for s in old if s not in kept]
    if not names:
        return ""
    cmd.sh(h, src = "updates/scripts/restart.sh", args = names, _become = True, _timeout = "5m")
    return "services"
