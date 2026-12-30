"""What nearly every host needs: its time zone, its locales and its time servers.

These are in different files on each system, and some need a command afterwards. All
functions need root: they take it, for a host whose user may become root. The name of
the host and the parameters of its kernel are operations of sidera, system.hostname
and system.sysctl.

  timezone(h, "Europe/Rome")
  locale(h, "it_IT.UTF-8", others = ["en_US.UTF-8"])
  time_servers(h, ["ntp1.example.com", "ntp2.example.com"])
"""

load("@op//cmd", "cmd")
load("@op//facts", "facts")
load("@op//pkg", "pkg")

REQUIRES = requires(sidera = "[0.18.0,)")

TOOLS = tools(
    # of the C library, of systemd or OpenRC, and of chrony
    optional = ["chronyc", "cp", "grep", "locale", "locale-gen", "ln", "rc-service", "rc-update", "restorecon", "sleep", "sort", "systemctl", "timedatectl", "tr"],
    provides = provides(packages = ["chrony", "glibc-langpack-*", "locales"]),
)

def timezone(h, zone):
    """Makes sure that a host shows the time of a zone.

    A service that runs goes on with the old zone until it starts again: restart those
    that write local times, such as cron and the log, if this returns True.

    Args:
      h (host): the host.
      zone (string): the name of the zone, such as "Europe/Rome" or "UTC".

    Returns:
      bool: whether something changed.

    Fails:
      When the name cannot be one. With precondition when the host has no time zones:
      the package tzdata has them. With invalid_argument when it does not know the zone.

    Example:
      timezone(h, "Europe/Rome")
    """
    if not re.match(r"[A-Za-z][A-Za-z0-9_+-]*(/[A-Za-z0-9][A-Za-z0-9_+-]*)*$", zone) or len(zone) > 64:
        fail("timezone %r: it must be a name such as Europe/Rome" % zone)
    return cmd.ensure(h, src = "base/scripts/timezone.sh", args = [zone], _become = True).changed

def locale(h, default, others = []):
    """Makes sure that a host has some locales, and sets the one of new sessions.

    For Debian, Ubuntu and Enterprise Linux. A locale sets the language of messages, the
    order of text and the form of dates and numbers. Services get it when they start
    again, and a session when it begins. Lines with LC_ and others stay as they are.

    Args:
      h (host): the host.
      default (string): the locale of new sessions, such as "it_IT.UTF-8" or "C.UTF-8".
      others (list[string]): more that the host has, for programs that ask for them.

    Returns:
      bool: whether something changed.

    Fails:
      When a name is not a locale of UTF-8. On Alpine and other systems, which have
      only parts of locales or keep them elsewhere. With invalid_argument when the host
      does not know the locale.

    Example:
      locale(h, "it_IT.UTF-8", others = ["en_US.UTF-8"])
    """
    names = [default] + others
    for n in names:
        if not re.match(r"(C|[a-z]{2,3}_[A-Z]{2})\.UTF-8$", n):
            fail("locale %r: it must be a name such as it_IT.UTF-8" % n)
    family = facts.gather(h, subsets = ["os"]).out.os.family
    if family == "alpine":
        fail("%s: Alpine has only parts of a locale: UTF-8 works without one, and the order of text, the decimal separator and the currency stay those of C. For translated dates, install musl-locales with pkg.package" % h.name)
    if family == "debian":
        packages = ["locales"]
    elif family == "redhat":
        packages = ["glibc-langpack-" + n.split("_")[0] for n in names if "_" in n]
    else:
        fail("%s: locale is for Debian, Ubuntu and Enterprise Linux, not for %s" % (h.name, family))
    installed = pkg.package(h, names = packages, _become = True).changed if packages else False
    return cmd.ensure(h, src = "base/scripts/locale.sh", args = names, _become = True).changed or installed

def time_servers(h, servers, keep = False, nts = False):
    """Makes sure that a host sets its clock by these servers.

    It configures what the host has, chrony or systemd-timesyncd, and installs chrony
    if it has neither. Then it waits until a server has answered; if none does, the
    host gets its old servers back.

    The list is the whole list: chrony chooses among all the servers it has, and could
    follow another one. So the other servers in its files become comments, those of the
    distribution too. If all of the list fail, the clock runs free. Servers that DHCP
    gives are not touched.

    Args:
      h (host): the host.
      servers (list[string]): the names or addresses of the servers. Four let chrony
        find one that is wrong; two do not say which.
      keep (bool): ask the other servers in the files of chrony too, and bring back
        those that this function turned off. Not with systemd-timesyncd, which asks its
        own servers only if it has no others.
      nts (bool): have the servers prove who they are, with NTS. All must know it, such
        as time.cloudflare.com. With chrony only.

    Returns:
      bool: whether something changed.

    Fails:
      When a name cannot be one of a server; in a container, whose clock is that of its
      host; when two programs set the clock, or one that this does not know; or when
      keep or nts is given on a host with systemd-timesyncd. With unavailable when no
      server answers.

    Example:
      time_servers(h, ["ntp1.example.com", "ntp2.example.com"])
      time_servers(h, ["time.cloudflare.com", "ptbtime1.ptb.de"], nts = True)
    """
    if not servers:
        fail("servers is empty: name one at least")
    for s in servers:
        if not re.match(r"[A-Za-z0-9][A-Za-z0-9.:-]{0,252}$", s):
            fail("servers: %r is not the name or the address of a server" % s)
    found = cmd.query(h, src = "base/scripts/clock.sh").out.stdout.split()
    if "container" in found:
        fail("%s is a container: its clock is that of the machine it runs on" % h.name)
    runs = [f.removesuffix("-runs") for f in found if f.endswith("-runs")]
    if "ntpd" in runs:
        fail("%s: an ntpd sets the clock, which this module does not know: stop and disable it first" % h.name)
    if len(runs) > 1:
        fail("%s: chrony and systemd-timesyncd both set the clock, and work against each other: stop and disable one first" % h.name)

    installed = False
    if runs == ["timesyncd"] or not runs and "chrony" not in found and "timesyncd" in found:
        if keep or nts:
            fail("%s has systemd-timesyncd, which has neither keep nor nts: install chrony for them" % h.name)
        return cmd.ensure(h, src = "base/scripts/timesyncd.sh", args = servers, _become = True).changed
    if "chrony" not in found:
        installed = pkg.package(h, name = "chrony", _become = True).changed
    return cmd.ensure(h, src = "base/scripts/chrony.sh", args = ["yes" if keep else "no", " nts" if nts else ""] + servers, _become = True).changed or installed
