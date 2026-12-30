"""What may come in to a host.

There are two ways, and a host has one of them. opened() and closed() change one rule
of the firewall that the host has already, firewalld or ufw. rules() makes a firewall
of its own with nftables, which drops all that it does not list, and refuses rules that
would lock sidera itself out.

  opened(h, port = 5432, source = "10.0.0.0/24")
  rules(h, accept = [{"port": 22, "source": "10.0.0.0/8"}, {"port": 443}])
"""

load("@op//cmd", "cmd")
load("@op//file", "file")
load("@op//pkg", "pkg")

REQUIRES = requires(sidera = "[0.24.0,)")

TOOLS = tools(
    # of the firewall that a host has, of systemd, and of the engines of containers
    optional = ["docker", "firewall-cmd", "grep", "podman", "systemctl", "systemd-run", "tr", "ufw"],
    # for rules()
    provides = provides(packages = ["nftables"], tools = ["nft"]),
)

def _address(text):
    """An address as a number, and how many bits it has; None if it is none."""
    if re.match(r"\d{1,3}(\.\d{1,3}){3}$", text):
        parts = [int(p) for p in text.split(".")]
        if max(parts) > 255 or ".".join([str(p) for p in parts]) != text:
            return None
        return ((parts[0] << 24) + (parts[1] << 16) + (parts[2] << 8) + parts[3], 32)
    if ":" not in text or not re.match(r"[0-9a-fA-F:]+$", text) or text.count("::") > 1 or ":::" in text:
        return None
    head, gap, tail = text.partition("::")
    left = head.split(":") if head else []
    right = tail.split(":") if tail else []
    missing = 8 - len(left) - len(right)
    if gap and missing < 1 or not gap and missing != 0:
        return None
    n = 0
    for p in left + ["0"] * missing + right:
        if not re.match(r"[0-9a-fA-F]{1,4}$", p):
            return None
        n = (n << 16) + int(p, 16)
    return (n, 128)

def _network(text):
    """The first address of a network, its length and the bits of its addresses."""
    address, slash, length = text.partition("/")
    a = _address(address)
    if a and (not slash or re.match(r"\d{1,3}$", length)):
        n, bits = a
        size = int(length) if slash else bits
        if size <= bits and n % (1 << (bits - size)) == 0:
            return struct(first = n, size = size, bits = bits)
    fail("source %r is not a network, such as 10.0.0.0/24 or fd00::/8, or an address" % text)

def _ports(port):
    """The first and the last port of 443 or "8000-8010"."""
    m = re.match(r"(\d{1,5})(-(\d{1,5}))?$", str(port))
    if type(port) in ["int", "string"] and m:
        first, dash, last = str(port).partition("-")
        first = int(first)
        last = int(last) if dash else first
        if 1 <= first and first <= last and last <= 65535:
            return (first, last)
    fail("port %r is not a port from 1 to 65535, or a range such as \"8000-8010\"" % (port,))

def _rule(port, source, protocol):
    """One rule, checked; its texts have one form only."""
    first, last = _ports(port)
    if protocol not in ["tcp", "udp"]:
        fail("protocol %r: it must be tcp or udp" % (protocol,))
    net = _network(source) if source else None
    if net and net.size == net.bits:
        source = source.partition("/")[0]
    return struct(first = first, last = last, port = str(first) if first == last else "%d-%d" % (first, last), source = source, net = net, protocol = protocol)

def _accepts(rule, client, port):
    """Whether a rule lets a new connection of a client in."""
    if rule.protocol != "tcp" or port < rule.first or port > rule.last:
        return False
    if not rule.net:
        return True
    n, bits = client
    return bits == rule.net.bits and n >> (bits - rule.net.size) == rule.net.first >> (bits - rule.net.size)

def _connection(h):
    """Where sidera's own connection comes from, as the host sees it, and its port."""
    words = cmd.query(h, script = 'printf "%s" "${SSH_CONNECTION:-}"').out.stdout.split()
    client = _address(words[0].partition("%")[0]) if len(words) == 4 else None
    if not client:
        fail("%s: the host does not say where sidera's SSH connection comes from, so nothing shows that the rules would accept it" % h.name)
    return struct(name = words[0], client = client, port = int(words[3]))

def _change(h, state, port, source, protocol, zone):
    """Changes one rule of the firewall that runs, for opened() and closed()."""
    r = _rule(port, source, protocol)
    if zone and not re.match(r"[A-Za-z0-9][A-Za-z0-9_-]*$", zone):
        fail("zone %r: it must be letters, digits, _ and -" % zone)
    if state == "absent":
        own = _connection(h)
        if _accepts(r, own.client, own.port):
            fail("%s: sidera itself comes in through port %d from %s: closing it could lock sidera out" % (h.name, own.port, own.name))
    return cmd.ensure(h, src = "firewall/scripts/port.sh", args = [state, r.port, r.protocol, r.source, zone], _become = True).changed

def opened(h, port, source = "", protocol = "tcp", zone = ""):
    """Makes sure that the firewall of a host lets a port in.

    It adds a rule to firewalld or ufw, whichever runs, now and for the next start. The
    other rules stay as they are.

    Args:
      h (host): the host.
      port (any): the port, or a range such as "8000-8010".
      source (string): the network or the address that may come in; empty for all.
      protocol (string): "tcp" or "udp".
      zone (string): the zone of firewalld; empty for its default one.

    Returns:
      bool: whether something changed.

    Fails:
      When a value is not a port, a network or a protocol. With precondition when
      neither firewall runs, and with unsupported for a zone of ufw.

    Example:
      opened(h, port = 5432, source = "10.0.0.0/24")
    """
    return _change(h, "present", port, source, protocol, zone)

def closed(h, port, source = "", protocol = "tcp", zone = ""):
    """Makes sure that the firewall of a host does not have a rule of opened().

    It removes that rule only, with the same port, source and protocol. Another rule may
    still let the port in, such as one for a wider network, or a service of firewalld.

    Args:
      h (host): the host.
      port (any): the port, or a range such as "8000-8010".
      source (string): the network or the address of the rule; empty for all.
      protocol (string): "tcp" or "udp".
      zone (string): the zone of firewalld; empty for its default one.

    Returns:
      bool: whether something changed.

    Fails:
      As opened(), and when the rule would let sidera's own SSH connection in.

    Example:
      closed(h, port = 5432, source = "10.0.0.0/24")
    """
    return _change(h, "absent", port, source, protocol, zone)

def _text(version, lines):
    """The file of nftables with some rules."""
    return template.render(src = "firewall/templates/rules.nft", version = version, rules = lines)

def rules(h, accept, replace = False, published = False):
    """Gives a host a firewall that drops all that comes in, but for a list.

    It is the table "inet sidera" of nftables, which is replaced in one step and loaded
    again at each start, before the network. Replies, what the host sends to itself, and
    the ICMP that networks need are always accepted. It is for what comes in to the host
    itself: ports that containers publish, and machines behind the host, pass by it. So
    it refuses a host where Docker or Podman publishes ports to other machines, unless
    published says that this is known.

    sidera must be able to come back. So it asks the host where its own SSH connection
    comes from, and refuses a list that would not accept a new one, also in a
    simulation. With a jump host, that is the address of the jump host. It knows of
    nobody else who needs to come in.

    Then it tries: the host loads new rules for a minute, sidera logs in once more, and
    only then do they stay. If that fails, the host goes back to its old rules itself.

    Args:
      h (host): the host.
      accept (list[dict]): what may come in. Each has a "port", which may be a range such
        as "8000-8010", and may have a "source", a network or an address, and a
        "protocol", "tcp" or "udp"; without them it is tcp from everywhere.
      replace (bool): turn firewalld or ufw off once the new rules are loaded, instead
        of refusing to work beside them. Their own rules are not taken over.
      published (bool): containers may publish ports, which stay open to everybody.

    Returns:
      bool: whether something changed.

    Fails:
      When the list would not accept sidera's own connection, or a value of it is not
      right. When firewalld or ufw runs and replace is not set, or another table of
      nftables drops what comes in: a packet must pass all of them. When a container
      publishes ports to other machines and published is not set. When sidera cannot
      log in under the new rules, which the host then takes back. With exit_code when
      nftables does not take the rules; those from before stay.

    Example:
      rules(h, accept = [{"port": 22, "source": "10.0.0.0/8"}, {"port": 443}, {"port": 53, "protocol": "udp"}])
    """
    wanted = []
    for a in accept:
        unknown = [k for k in a if k not in ["port", "protocol", "source"]]
        if unknown or "port" not in a:
            fail("accept: %r: it must have a port, and may have a source and a protocol" % (a,))
        wanted.append(_rule(a["port"], a.get("source", ""), a.get("protocol", "tcp")))

    own = _connection(h)
    if not any([_accepts(r, own.client, own.port) for r in wanted]):
        fail("%s: the rules would lock sidera out: accept port %d from %s" % (h.name, own.port, own.name))
    found = [o for o in cmd.query(h, src = "firewall/scripts/others.sh", _become = True).out.stdout.split("\n") if o]
    containers = [o.removeprefix("container ") for o in found if o.startswith("container ")]
    if containers and not published:
        fail("%s: these rules do not filter the ports that containers publish: %s. Publish them on 127.0.0.1, or set published = True to leave them open" % (h.name, "; ".join(containers)))
    tables = [o for o in found if o.startswith("table ")]
    others = [o for o in found if o in ["firewalld", "ufw"]]
    if tables:
        fail("%s: nftables has a %s that drops what comes in, and a packet must pass both: remove it first" % (h.name, tables[0]))
    if others and not replace:
        fail("%s: %s runs, and a packet must pass both firewalls: use opened(), or replace = True to turn it off" % (h.name, others[0]))

    lines = [
        ("%s saddr %s " % ("ip" if r.net.bits == 32 else "ip6", r.source) if r.net else "") + "%s dport %s" % (r.protocol, r.port)
        for r in wanted
    ]
    # The host shows by this number which rules it has loaded.
    version = str(hash(_text("", lines)) & 0xffffffff)
    changed = [
        pkg.package(h, name = "nftables", _become = True, _timeout = "10m").changed,
        file.content(h, path = "/etc/sidera-firewall.next", mode = "0644", owner = "root", group = "root", validate = ["nft", "-c", "-f", "{}"], _become = True,
            data = _text(version, lines)).changed,
        file.copy(h, src = "firewall/templates/sidera-firewall.service", dest = "/etc/systemd/system/sidera-firewall.service", mode = "0644", owner = "root", group = "root", _become = True).changed,
    ]
    if cmd.query(h, src = "firewall/scripts/loaded.sh", args = [version], _become = True).out.stdout.strip() != "yes":
        cmd.sh(h, src = "firewall/scripts/try.sh", _become = True)
        # shorter than the minute after which the host goes back
        tried = attempt(wait_for, h, condition = "login", timeout = "40s")
        if tried.error:
            fail("%s: sidera cannot log in under the new rules, so the host goes back to the old ones within a minute: %s" % (h.name, tried.error))
    changed.append(cmd.ensure(h, src = "firewall/scripts/load.sh", args = [version], _become = True).changed)
    if others:
        # Only now: there is no moment without a firewall.
        cmd.sh(h, src = "firewall/scripts/off.sh", args = others, _become = True)
    return any(changed) or bool(others)

def no_rules(h):
    """Makes sure that a host does not have the firewall of rules().

    Everything can come in then, unless the host has another firewall. One that rules()
    turned off stays off.

    Args:
      h (host): the host.

    Returns:
      bool: whether something changed.

    Example:
      no_rules(h)
    """
    return cmd.ensure(h, src = "firewall/scripts/remove.sh", _become = True).changed
