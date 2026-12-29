"""Sections 3 and 4, network: protocols, kernel parameters and the firewall.

network() runs them all; harden() of install.star calls it.
"""

load("@op//cmd", "cmd")
load("@op//pkg", "pkg")
load("@op//service", "service")
load("//cis/ubuntu-26.04/rules/common.star", "conf", "put", "settings")
load("//cis/ubuntu-26.04/rules/setup.star", "block_modules")

TOOLS = tools(
    required = ["grep", "sort", "sysctl", "tr"],
    provides = provides(packages = ["ufw"], tools = ["ufw"]),
)

# 3.2: protocols that few hosts use.
PROTOCOLS = ["atm", "can", "dccp", "rds", "sctp", "tipc"]

# Kernel parameters: those of 1.3, 1.5 and 3.3 that are not of an interface.
SYSCTL = {
    # 1.5
    "kernel.randomize_va_space": 2,
    "kernel.yama.ptrace_scope": 1,
    "fs.protected_hardlinks": 1,
    "fs.protected_symlinks": 1,
    "fs.suid_dumpable": 0,
    "kernel.dmesg_restrict": 1,
    "kernel.kptr_restrict": 1,
    # 1.3.1.4
    "kernel.apparmor_restrict_unprivileged_unconfined": 1,
    # 3.3
    "net.ipv4.icmp_ignore_bogus_error_responses": 1,
    "net.ipv4.icmp_echo_ignore_broadcasts": 1,
    "net.ipv4.tcp_syncookies": 1,
}

# 3.3, for all interfaces and for new ones.
SYSCTL_IPV4 = {
    "accept_redirects": 0,
    "accept_source_route": 0,
    "log_martians": 1,
    "rp_filter": 1,
    "secure_redirects": 0,
    "send_redirects": 0,
}
# The same, for IPv6.
SYSCTL_IPV6 = {"accept_ra": 0, "accept_redirects": 0, "accept_source_route": 0}

def sysctl(h, p):
    """Sets the kernel parameters, now and for every start (1.3, 1.5 and 3.3).

    It turns off those lines of other files that say otherwise. Without p.containers the
    host forwards no packets, between interfaces or to its own loopback addresses.

    Args:
      h (host): the host, as root.
      p (struct): the parameters of the course: containers.

    Example:
      sysctl(h, p)
    """
    values = dict(SYSCTL)
    for scope in ["all", "default"]:
        for k, v in SYSCTL_IPV4.items():
            values["net.ipv4.conf.%s.%s" % (scope, k)] = v
        for k, v in SYSCTL_IPV6.items():
            values["net.ipv6.conf.%s.%s" % (scope, k)] = v
    if not p.containers:
        values["net.ipv4.ip_forward"] = 0
        values["net.ipv4.conf.all.route_localnet"] = 0
        for family in ["ipv4", "ipv6"]:
            for scope in ["all", "default"]:
                values["net.%s.conf.%s.forwarding" % (family, scope)] = 0

    # after 99-sysctl.conf, so that this one has the last word
    path = "/etc/sysctl.d/99-z-cis.conf"
    put(h, path, conf("kernel parameters", settings(values, " = ")))
    cmd.ensure(
        h,
        src = "cis/scripts/network_sysctl.sh",
        args = [path],
        _name = "kernel parameters set elsewhere",
    )
    cmd.ensure(
        h,
        src = "cis/scripts/network_sysctl_load.sh",
        args = [path],
        _name = "load kernel parameters",
    )

def firewall(h, p):
    """Closes every port but those asked for, with ufw (4).

    The port of this connection is always open. ufw keeps these rules and no others: what
    somebody else added to it goes. With p.containers forwarded packets pass. At level 2 what
    goes out is denied unless it is TCP or UDP, so the host cannot ping others.

    Args:
      h (host): the host, as root.
      p (struct): the parameters of the course: level, tcp_ports and containers.

    Fails:
      When ufw refuses a rule. If it was off, it stays off then.

    Example:
      firewall(h, p)
    """
    pkg.package(h, name = "ufw")

    # the port of this connection is always open
    ports = sorted({n: True for n in [h.port or 22] + p.tcp_ports}.keys())
    cmd.ensure(
        h,
        src = "cis/ubuntu-26.04/rules/network_ufw.sh",
        args = ["deny" if p.level > 1 else "allow", "allow" if p.containers else "deny"] + [str(n) for n in ports],
        _name = "firewall",
    )

    # it starts ufw with the host
    service.service(h, name = "ufw", state = "started", enabled = True)

def network(h, p):
    """Applies both sections; level 2 also denies what goes out and is not TCP or UDP.

    Args:
      h (host): the host, as root.
      p (struct): the parameters of the course: level, containers and tcp_ports.

    Fails:
      As firewall().

    Example:
      network(h.as_user("root"), ctx.params)
    """
    block_modules(h, "protocols", PROTOCOLS)
    sysctl(h, p)
    firewall(h, p)
