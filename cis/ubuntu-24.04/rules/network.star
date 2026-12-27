"""Sections 3 and 4, network: protocols, kernel parameters and the firewall.

network() runs them all; harden() of install.star calls it.
"""

load("@op//cmd", "cmd")
load("@op//pkg", "pkg")
load("@op//service", "service")
load("//cis/ubuntu-24.04/rules/common.star", "conf", "put", "settings")
load("//cis/ubuntu-24.04/rules/setup.star", "block_modules")

TOOLS = tools(
    required = ["grep", "sysctl"],
    provides = provides(packages = ["nftables"], tools = ["nft"]),
)

# Kernel parameters: those of 1.5 and 3.3 that are not of an interface.
SYSCTL = {
    # 1.5
    "kernel.randomize_va_space": 2,
    "kernel.yama.ptrace_scope": 1,
    "fs.suid_dumpable": 0,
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

# The rules of the firewall: what they do not accept is dropped.
RULES = """#!/usr/sbin/nft -f
# CIS Ubuntu 24.04: firewall. Managed by sidera.

# only this table: other tables belong to others (containers, VPN)
table inet filter
delete table inet filter

table inet filter {
	chain input {
		type filter hook input priority 0; policy drop;
		iif lo accept
		ip saddr 127.0.0.0/8 counter drop
		ip6 saddr ::1 counter drop
		ct state established,related accept
		ct state invalid drop
		meta l4proto { icmp, ipv6-icmp } accept
		udp dport { 68, 546 } accept comment "DHCP"
		tcp dport { {{range $i, $p := .ports}}{{if $i}}, {{end}}{{$p}}{{end}} } ct state new accept
	}
	chain forward {
		type filter hook forward priority 0; policy {{if .containers}}accept{{else}}drop{{end}};
	}
	chain output {
		type filter hook output priority 0; policy drop;
		oif lo accept
		meta l4proto { tcp, udp, icmp, ipv6-icmp } ct state new,established,related accept
	}
}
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
        values["net.ipv6.conf.all.forwarding"] = 0

    # after 99-sysctl.conf, so that this one has the last word
    path = "/etc/sysctl.d/99-z-cis.conf"
    put(h, path, conf("kernel parameters", settings(values, " = ")))
    cmd.ensure(
        h,
        src = "cis/ubuntu-24.04/rules/network_sysctl.sh",
        args = [path],
        _name = "kernel parameters set elsewhere",
    )
    cmd.ensure(
        h,
        src = "cis/ubuntu-24.04/rules/network_sysctl_load.sh",
        args = [path],
        _name = "load kernel parameters",
    )

def firewall(h, p):
    """Closes every port but those asked for, with nftables (4).

    It is the only firewall: ufw goes. The port of this connection is always open. With
    p.containers forwarded packets pass.

    Args:
      h (host): the host, as root.
      p (struct): the parameters of the course: tcp_ports and containers.

    Fails:
      When nft refuses the rules. They are not loaded then.

    Example:
      firewall(h, p)
    """
    pkg.package(h, name = "nftables")

    # the port of this connection is always open
    ports = sorted({n: True for n in [h.port or 22] + p.tcp_ports}.keys())
    changed = put(h, "/etc/inet-filter.rules", template.render(RULES, ports = ports, containers = p.containers), mode = "0600")
    changed = put(h, "/etc/nftables.conf", """#!/usr/sbin/nft -f
# CIS Ubuntu 24.04: firewall. Managed by sidera.
include "/etc/inet-filter.rules"
""", mode = "0755") or changed
    cmd.query(h, script = "nft -c -f /etc/nftables.conf", _name = "check the rules")
    pkg.package(h, name = "ufw", state = "absent")
    service.service(h, name = "nftables", state = "started", enabled = True)
    if changed:
        service.reload(h, name = "nftables")

def network(h, p):
    """Applies both sections; level 2 also blocks protocols that few hosts use.

    Args:
      h (host): the host, as root.
      p (struct): the parameters of the course: level, containers and tcp_ports.

    Fails:
      As firewall().

    Example:
      network(h.as_user("root"), ctx.params)
    """
    if p.level > 1:
        block_modules(h, "protocols", ["dccp", "tipc", "rds", "sctp"])
    sysctl(h, p)
    firewall(h, p)
