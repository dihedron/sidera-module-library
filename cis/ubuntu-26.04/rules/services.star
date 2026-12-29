"""Section 2, services: what should not be there, the time, jobs and mail.

services() runs them all; harden() of install.star calls it.
"""

load("@op//file", "file")
load("@op//pkg", "pkg")
load("@op//service", "service")
load("//cis/ubuntu-26.04/rules/common.star", "conf", "directory", "put")

TOOLS = tools(
    provides = provides(packages = ["chrony", "postfix"]),
)

# 2.1: servers that few hosts need; a host that does names them in keep.
SERVERS = [
    "apache2", "autofs", "avahi-daemon", "bind9", "cups", "dnsmasq", "dovecot-imapd", "dovecot-pop3d",
    "inetutils-telnetd", "isc-dhcp-server", "kea", "kea-dhcp-ddns-server", "kea-dhcp4-server",
    "kea-dhcp6-server", "nfs-kernel-server", "nginx", "rpcbind", "rsync", "samba", "slapd", "snmpd",
    "squid", "telnetd", "tftpd-hpa", "vsftpd", "xinetd", "xserver-common", "ypserv",
]

# 2.3: the servers that the audit wants to see, of the pool of Ubuntu.
POOL = ["%d.ubuntu.pool.ntp.org" % i for i in range(4)]
# Where Ubuntu names its own servers, which prove who they are (NTS).
UBUNTU_SOURCES = "/etc/chrony/sources.d/ubuntu-ntp-pools.sources"

# 2.2: clients of protocols without encryption.
CLIENTS = ["ftp", "inetutils-telnet", "ldap-utils", "nis", "rsh-client", "talk", "telnet", "tnftp"]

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

    Ubuntu 26.04 asks its own servers, which prove who they are (NTS), and prefers them.
    Without servers they stay, and those of POOL come next to them.

    Args:
      h (host): the host, as root.
      servers (list[string]): the time servers, instead of all those; empty for them.

    Example:
      clock(h, ["ntp1.example.com", "ntp2.example.com"])
    """
    pkg.package(h, name = "chrony")
    changed = put(h, "/etc/chrony/conf.d/cis.conf", conf("time", ["server %s iburst" % s for s in servers or POOL]))
    if servers:
        changed = file.absent(h, path = UBUNTU_SOURCES).changed or changed
    service.service(h, name = "chrony", state = "started", enabled = True)
    if changed:
        service.restart(h, name = "chrony")

def jobs(h):
    """Has only root read the tables of cron, and use cron and at (2.4).

    Who else may use them goes into /etc/cron.allow and /etc/at.allow, which stay as they
    are when they are there.

    Args:
      h (host): the host, as root.

    Example:
      jobs(h)
    """
    service.service(h, name = "cron", state = "started", enabled = True)
    file.attrs(h, path = "/etc/crontab", mode = "0600", owner = "root", group = "root")
    for name in ["hourly", "daily", "weekly", "monthly", "yearly", "d"]:
        directory(h, "/etc/cron." + name, mode = "0700")
    for name, group in {"cron": "crontab", "at": "root"}.items():
        path = "/etc/%s.allow" % name
        if not file.stat(h, path = path).out.exists:
            put(h, path, "", mode = "0640")
        file.attrs(h, path = path, mode = "0640", owner = "root", group = group)
        file.absent(h, path = "/etc/%s.deny" % name)

def mail(h):
    """Has postfix take mail from the host itself only (2.1.22).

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
      p (struct): the parameters of the course: keep and ntp.
      installed (dict): the packages of the host by name, from facts.gather.

    Example:
      services(h.as_user("root"), ctx.params, f.packages)
    """
    packages(h, p.keep, installed)
    clock(h, p.ntp)
    mail(h)
    jobs(h)
