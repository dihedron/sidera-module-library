"""Looks after a directory made by openldap.star.

Every host of a directory accepts writes, so there is no leader. status() says how
each one is, and changes nothing. stop() takes one out, and rejoin() brings it
back. upgrade() installs newer packages while clients go on with the other hosts,
and uninstall() removes OpenLDAP, and its data only if it is told to.
"""

load("@op//cmd", "cmd")
load("@op//file", "file")
load("@op//pkg", "pkg")
load("@op//service", "service")
load("//openldap/openldap.star", "LAYOUTS", "answers", "base_of", "packaged_off", "service_of", "version_of")
load("//platform/platform.star", "platforms", "removed")

REQUIRES = requires(sidera = "[0.18.0,)")

TOOLS = tools(
    optional = ["ldapsearch", "readlink", "sort"],
    # upgrade() installs the newest of these
    provides = provides(packages = ["ldap-utils", "openldap", "openldap-back-mdb", "openldap-clients", "openldap-overlay-syncprov", "openldap-server--", "openldap-servers", "openldap26-server", "slapd"]),
)

def _changes(h, base):
    """Asks a host which changes it holds.

    Returns None if slapd does not answer, or by the ID of each server the time and
    the number of its last change, a text that grows with each change.
    """
    if not attempt(answers, h).ok:
        return None
    out = cmd.query(h, src = "openldap/scripts/state.sh", args = [base], _become = True).out.stdout
    return {f[2]: f[0] + f[1] for f in [l.split("#") for l in out.splitlines()]}

def _role(h, base, seen, newest):
    """Tells how a host is, from the changes it held and the newest of all hosts.

    While clients write the hosts always differ by a moment. One is behind only if it
    does not get what the others had already at the first look.
    """
    if seen == None:
        return "no answer"
    if seen == newest or attempt(lambda: retry(lambda: _reached(h, base, newest), attempts = 4, delay = "1s")).ok:
        return "serves"
    return "behind"

def _reached(h, base, newest):
    """Fails unless a host holds the changes in newest, or later ones."""
    now = _changes(h, base) or {}
    if [server for server, last in newest.items() if now.get(server, "") < last]:
        fail("openldap: %s is behind" % h.name)

def status(hosts, domain):
    """Tells how each host of the directory is.

    It needs no password, and changes nothing.

    Args:
      hosts (list[host]): all the hosts, the stopped ones too.
      domain (string): the DNS domain of the directory.

    Returns:
      dict: "members", from the name of each host to "serves", "behind" for one that
        serves and does not get a change that another one has within some seconds, or
        "no answer".

    Example:
      log.info(str(status(hosts, "example.org")))
    """
    base = base_of(domain)
    seen = dict(zip([h.name for h in hosts], join([spawn(_changes, h, base) for h in hosts])))
    newest = {}
    for changes in seen.values():
        for server, last in (changes or {}).items():
            newest[server] = max(last, newest.get(server, ""))
    return {"members": dict(zip(seen.keys(), join([spawn(_role, h, base, seen[h.name], newest) for h in hosts])))}

def _place(hosts, name):
    """Finds a host by its name; it fails when there is none."""
    for h in hosts:
        if h.name == name:
            return h
    fail("%s is not a host of the directory: want one of %s" % (name, ", ".join([h.name for h in hosts])))

def _whole(hosts, domain):
    """Fails unless every host serves and holds the same."""
    out = ["%s: %s" % (n, m) for n, m in status(hosts, domain)["members"].items() if m != "serves"]
    if out:
        fail("openldap: %s" % ", ".join(out))

def stop(hosts, domain, name):
    """Takes a host out of the directory, until rejoin().

    Clients that name the other hosts too go on with those. slapd does not start at
    boot. A host that is stopped already stays so.

    Args:
      hosts (list[host]): all the hosts of the directory.
      domain (string): its DNS domain.
      name (string): the host to stop.

    Returns:
      dict: what status() gives.

    Fails:
      When name is no host of the directory, no other host serves, or none of them has
      all the changes; nothing is changed then.

    Example:
      stop(hosts, "example.org", "ldap2")
    """
    h = _place(hosts, name)
    p = platforms([h], sorted(LAYOUTS), "openldap")[name]
    now = status(hosts, domain)["members"]
    if now[name] != "no answer" and "serves" not in [m for n, m in now.items() if n != name]:
        fail("openldap: without %s nobody would serve with all the changes: %s" % (name, now))
    service.service(h, name = service_of(p), state = "stopped", enabled = False, _become = True)
    return status(hosts, domain)

def rejoin(hosts, domain, name):
    """Brings a host back, and waits until it holds what it missed.

    Args:
      hosts (list[host]): all the hosts of the directory.
      domain (string): its DNS domain.
      name (string): the host to bring back. One that serves stays as it is.

    Returns:
      dict: what status() gives.

    Fails:
      When name is no host of the directory; nothing is changed then. When slapd does
      not answer within 30 seconds, or lacks changes after ten minutes.

    Example:
      rejoin(hosts, "example.org", "ldap2")
    """
    h = _place(hosts, name)
    p = platforms([h], sorted(LAYOUTS), "openldap")[name]
    r = service.service(h, name = service_of(p), state = "started", enabled = True, _become = True)
    if not is_known(r.out.active):
        return status(hosts, domain)  # simulate: it is still stopped
    retry(lambda: answers(h), attempts = 30, delay = "1s")
    return retry(lambda: _caught_up(hosts, domain, name), attempts = 100, delay = "6s")

def _caught_up(hosts, domain, name):
    """Gives the status, once a host is not behind."""
    st = status(hosts, domain)
    if st["members"][name] != "serves":
        fail("openldap: %s: %s" % (name, st["members"][name]))
    return st

def upgrade(hosts, domain):
    """Installs the newest packages of the distributions, one host after another.

    The next host begins only when every one serves and holds the same. A run that
    broke off goes on where it was. When there is nothing newer, nothing restarts. The
    distributions decide on the versions, which may differ.

    Args:
      hosts (list[host]): all the hosts of the directory.
      domain (string): its DNS domain.

    Returns:
      map[string, string]: by the name of the host, the version of slapd.

    Fails:
      Before anything changes, when a host does not serve, or lacks changes. Later,
      when a host does not come back within two minutes: the next ones stay as they
      are.

    Example:
      upgrade(hosts, "example.org")
    """
    ps = platforms(hosts, sorted(LAYOUTS), "openldap")
    _whole(hosts, domain)
    for h in hosts:
        p = ps[h.name]
        changed = pkg.package(h, names = LAYOUTS[p.family].packages, state = "latest", update_cache = True, _become = True, _timeout = "10m").changed
        packaged_off(h, p)
        if not changed and not cmd.query(h, src = "openldap/scripts/outdated.sh", _become = True).out.stdout:
            continue
        if not service.restart(h, name = service_of(p), _become = True).skipped:
            retry(lambda: _whole(hosts, domain), attempts = 60, delay = "2s")
    return {h.name: version_of(h) for h in hosts}

def uninstall(hosts, domain, data = False, confirm = ""):
    """Removes the server of OpenLDAP and its service from the hosts.

    The database, the settings, the certificates and the keys stay, so that directory()
    makes the same one of them again; with data they go too, for good. The clients of
    OpenLDAP and the user of slapd stay.

    Args:
      hosts (list[host]): all the hosts of the directory.
      domain (string): its DNS domain, for confirm.
      data (bool): delete the database, the settings, the certificates and the keys too.
      confirm (string): with data, the domain.

    Fails:
      Before anything changes: with data, when confirm is not the domain, or a host runs
      a system that the module does not support.

    Example:
      uninstall(hosts, "example.org")
    """
    if data and confirm != domain:
        fail("openldap: this deletes the directory of %s for good: give confirm = %r" % (domain, domain))
    ps = platforms(hosts, sorted(LAYOUTS), "openldap")
    join([spawn(_remove, h, ps[h.name], data) for h in hosts])

def _remove(h, p, data):
    """Removes OpenLDAP's server from one host."""
    f = LAYOUTS[p.family]
    removed(h, p, service_of(p))
    # What a client needs may be in use by something else.
    server = [n for n in f.packages if n not in ["ldap-utils", "openldap-clients"]]
    pkg.package(h, names = server, state = "absent", _become = True, _timeout = "10m")
    if data:
        # as the user that the package gives the parent to, which outlives the package
        file.absent(h, path = f.data, recurse = True, _become = f.user)
        file.absent(h, path = f.etc + "/tls", recurse = True, _become = True)
        file.absent(h, path = f.etc + "/iam.conf", _become = True)
