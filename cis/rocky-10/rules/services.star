"""Section 2, services: what should not be there, the time, jobs and mail.

services() runs them all; harden() of install.star calls it.
"""

load("@op//file", "file")
load("@op//pkg", "pkg")
load("@op//service", "service")
load("//cis/rocky-10/rules/common.star", "conf", "directory", "put")

TOOLS = tools(
    provides = provides(packages = ["chrony", "postfix"]),
)

# 2.1: servers that few hosts need; a host that does names them in keep.
SERVERS = [
    "autofs", "avahi", "bind", "bluez", "cups", "cyrus-imapd", "dnsmasq", "dovecot", "gdm", "httpd",
    "kea", "net-snmp", "nfs-utils", "nginx", "rpcbind", "rsync-daemon", "samba", "squid", "telnet-server",
    "tftp-server", "vsftpd", "xorg-x11-server-Xwayland",
]

# 2.2: clients of protocols without encryption.
CLIENTS = ["ftp", "openldap-clients", "telnet", "tftp"]

def packages(h, keep, installed):
    """Removes the packages of SERVERS and CLIENTS that the host has.

    Args:
      h (host): the host, as root.
      keep (list[string]): those that it needs, which stay.
      installed (dict): the packages of the host by name, from facts.gather.

    Example:
      packages(h, ["nginx"], facts.gather(h, subsets = ["packages"]).out.packages)
    """
    unwanted = [name for name in SERVERS + CLIENTS if name in installed and name not in keep]
    if unwanted:
        pkg.package(h, names = unwanted, state = "absent")

def clock(h, servers):
    """Keeps the time with chrony (2.3).

    Args:
      h (host): the host, as root.
      servers (list[string]): the time servers.

    Example:
      clock(h, ["0.rocky.pool.ntp.org", "1.rocky.pool.ntp.org"])
    """
    pkg.package(h, name = "chrony")
    changed = put(h, "/etc/chrony.conf", conf("time", ["server %s iburst" % s for s in servers] + [
        "driftfile /var/lib/chrony/drift",
        "makestep 1.0 3",
        "rtcsync",
        "keyfile /etc/chrony.keys",
        "ntsdumpdir /var/lib/chrony",
        "logdir /var/log/chrony",
    ]))
    file.line(h, path = "/etc/sysconfig/chronyd", line = 'OPTIONS="-F 2 -u chrony"', match = "^OPTIONS=")
    service.service(h, name = "chronyd", state = "started", enabled = True)
    if changed:
        service.restart(h, name = "chronyd")

def jobs(h):
    """Has only root read the tables of cron, and use cron and at (2.4).

    Who else may use them goes into /etc/cron.allow and /etc/at.allow, which stay as they
    are when they are there.

    Args:
      h (host): the host, as root.

    Example:
      jobs(h)
    """
    service.service(h, name = "crond", state = "started", enabled = True)
    file.attrs(h, path = "/etc/crontab", mode = "0600", owner = "root", group = "root")
    for name in ["hourly", "daily", "weekly", "monthly", "yearly", "d"]:
        directory(h, "/etc/cron." + name, mode = "0700")
    for name, group in {"cron": "root", "at": "root"}.items():
        path = "/etc/%s.allow" % name
        if not file.stat(h, path = path).out.exists:
            put(h, path, "", mode = "0640")
        file.attrs(h, path = path, mode = "0640", owner = "root", group = group)
        file.absent(h, path = "/etc/%s.deny" % name)

def cockpit(h, keep):
    """Turns off the web console of the system, which would listen for logins (2.1.3, level 2).

    Args:
      h (host): the host, as root.
      keep (list[string]): the packages that the host needs; with "cockpit" it stays on.

    Example:
      cockpit(h, ["nginx"])
    """
    if "cockpit" in keep:
        return
    for unit in ["cockpit.socket", "cockpit.service"]:
        if file.stat(h, path = "/usr/lib/systemd/system/" + unit).out.exists:
            service.service(h, name = unit, state = "stopped", masked = True)

def mail(h):
    """Has postfix take mail from the host itself only (2.1.21).

    AIDE and auditd write to root with it.

    Args:
      h (host): the host, as root.

    Example:
      mail(h)
    """
    pkg.package(h, name = "postfix")
    if file.line(
        h,
        path = "/etc/postfix/main.cf",
        line = "inet_interfaces = loopback-only",
        match = "^inet_interfaces\\s*=",
    ).changed:
        service.restart(h, name = "postfix")

def services(h, p, installed):
    """Applies the whole section.

    Args:
      h (host): the host, as root.
      p (struct): the parameters of the course: level, keep and ntp.
      installed (dict): the packages of the host by name, from facts.gather.

    Example:
      services(h.as_user("root"), ctx.params, f.packages)
    """
    packages(h, p.keep, installed)
    clock(h, p.ntp)
    mail(h)
    if p.level > 1:
        cockpit(h, p.keep)
    jobs(h)
