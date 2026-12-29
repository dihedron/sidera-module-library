"""Sections 3 and 4, network: protocols, kernel parameters and the firewall.

network() runs them all; harden() of install.star calls it.
"""

load("@op//cmd", "cmd")
load("@op//file", "file")
load("@op//pkg", "pkg")
load("@op//service", "service")
load("//cis/rocky-10/rules/common.star", "conf", "put", "settings")
load("//cis/rocky-10/rules/setup.star", "block_modules")

TOOLS = tools(
    required = ["grep", "sysctl"],
    provides = provides(packages = ["nftables", "firewalld"], tools = ["firewall-offline-cmd"]),
)

# 3.2: protocols that few hosts use.
PROTOCOLS = ["atm", "can", "dccp", "rds", "sctp", "tipc"]

# Kernel parameters: those of 1.5 and 3.3 that are not of an interface.
SYSCTL = {
    # 1.5
    "kernel.randomize_va_space": 2,
    "kernel.yama.ptrace_scope": 1,
    "fs.protected_hardlinks": 1,
    "fs.protected_symlinks": 1,
    "fs.suid_dumpable": 0,
    "kernel.dmesg_restrict": 1,
    "kernel.kptr_restrict": 1,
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

# 4: everything else is dropped.
ZONE = """<?xml version="1.0" encoding="utf-8"?>
<!-- CIS Rocky Linux 10: firewall. Managed by sidera. -->
<zone>
  <short>Public</short>
  <service name="dhcpv6-client"/>
{{- range .ports}}
  <port port="{{.}}" protocol="tcp"/>
{{- end}}
  <forward/>
</zone>
"""

# What lo may do: it is trusted, but not what claims to be lo.
TRUSTED = """<?xml version="1.0" encoding="utf-8"?>
<!-- CIS Rocky Linux 10: firewall. Managed by sidera. -->
<zone target="ACCEPT">
  <short>Trusted</short>
  <interface name="lo"/>
  <rule family="ipv4">
    <source address="127.0.0.1"/>
    <destination address="127.0.0.1" invert="True"/>
    <drop/>
  </rule>
  <rule family="ipv6">
    <source address="::1"/>
    <destination address="::1" invert="True"/>
    <drop/>
  </rule>
  <forward/>
</zone>
"""

def sysctl(h, p):
    """Sets the kernel parameters, now and for every start (1.5 and 3.3).

    It turns off those lines of other files that say otherwise. Without p.containers the
    host forwards no packets.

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
    """Closes every port but those asked for, with firewalld (4).

    The service of nftables goes off, as firewalld uses nftables itself. The port of this
    connection is always open.

    Args:
      h (host): the host, as root.
      p (struct): the parameters of the course: tcp_ports.

    Fails:
      When firewalld refuses the zones. It is not started or reloaded then.

    Example:
      firewall(h, p)
    """
    pkg.package(h, names = ["nftables", "firewalld"])

    # the port of this connection is always open, and before firewalld starts
    ports = sorted({n: True for n in [h.port or 22] + p.tcp_ports}.keys())
    changed = put(h, "/etc/firewalld/zones/public.xml", template.render(ZONE, ports = ports), mode = "0600")
    changed = put(h, "/etc/firewalld/zones/trusted.xml", TRUSTED, mode = "0600") or changed
    for k, v in {"DefaultZone": "public", "FirewallBackend": "nftables"}.items():
        file.line(h, path = "/etc/firewalld/firewalld.conf", line = "%s=%s" % (k, v), match = "^%s=" % k)
    # a simulation on a host without firewalld has nothing to check
    cmd.query(h, script = "! command -v firewall-offline-cmd >/dev/null || firewall-offline-cmd --check-config", _name = "check the zones")
    service.service(h, name = "nftables", state = "stopped", masked = True)
    service.service(h, name = "firewalld", state = "started", enabled = True)
    if changed:
        service.reload(h, name = "firewalld")

def network(h, p):
    """Applies both sections.

    Args:
      h (host): the host, as root.
      p (struct): the parameters of the course: containers and tcp_ports.

    Fails:
      As firewall().

    Example:
      network(h.as_user("root"), ctx.params)
    """
    block_modules(h, "protocols", PROTOCOLS)
    sysctl(h, p)
    firewall(h, p)
