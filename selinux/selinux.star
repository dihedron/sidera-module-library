"""What SELinux lets a service do, on Enterprise Linux.

Its switches, the labels of files, and the ports of a service: what a service needs
that keeps its files or listens elsewhere than usual. All functions need root: they
take it, for a host whose user may become root. Each changes the running system and
what holds after the next start.

  context(h, "/srv/www(/.*)?", "httpd_sys_content_t")
  port(h, 8444, "http_port_t")
  boolean(h, "httpd_can_network_connect", True)
"""

load("@op//cmd", "cmd")
load("@op//pkg", "pkg")

REQUIRES = requires(sidera = "[0.18.0,)")

TOOLS = tools(
    # every Enterprise Linux with SELinux has them
    optional = ["restorecon", "selinuxenabled", "setsebool"],
    provides = provides(packages = ["policycoreutils-python-utils"], tools = ["semanage"]),
)

def _check(kind, value, pattern, words):
    """Refuses a value that does not look as it must."""
    if type(value) != "string" or not re.match(pattern, value):
        fail("%s %r: it must be %s" % (kind, value, words))

def _type(type_):
    """Refuses what is not the name of a type."""
    _check("type", type_, r"[a-z][a-z0-9_]*_t$", "the name of a type, such as httpd_sys_content_t")

def _tool(h):
    """Installs semanage, on a host where SELinux is on."""
    # a host without SELinux says so before anything is installed
    on = cmd.query(h, script = "selinuxenabled", ok_codes = [0, 1, 127]).out
    if on.exit_code != 0:
        fail("%s: SELinux is off on this host, or it has none" % h.name)
    return pkg.package(h, name = "policycoreutils-python-utils", _become = True, _timeout = "10m").changed

def _files(h, args):
    """Runs the script for the types of files."""
    tool = _tool(h)
    return cmd.ensure(h, src = "selinux/scripts/context.sh", args = args, _become = True, _timeout = "10m").changed or tool

def _ports(h, args):
    """Runs the script for the types of ports."""
    tool = _tool(h)
    return cmd.ensure(h, src = "selinux/scripts/port.sh", args = args, _become = True, _timeout = "10m").changed or tool

def boolean(h, name, value):
    """Turns a switch of the policy on or off, now and after the next start.

    getsebool -a lists those of a host, and semanage boolean -l says what each does.

    Args:
      h (host): the host.
      name (string): the boolean.
      value (bool): whether it is on.

    Returns:
      bool: whether something changed.

    Fails:
      When SELinux is off. With not_found when the policy has no such boolean.

    Example:
      boolean(h, "httpd_can_network_connect", True)
    """
    _check("boolean", name, r"[a-z][a-z0-9_]*$", "lower-case letters, digits and _")
    if type(value) != "bool":
        fail("%s: want True or False, not %r" % (name, value))
    tool = _tool(h)
    return cmd.ensure(h, src = "selinux/scripts/boolean.sh", args = [name, "on" if value else "off"], _become = True, _timeout = "10m").changed or tool

def _base(pattern):
    """Gives the directory or file that a pattern begins with, where restorecon looks."""
    _check("pattern", pattern, r"/[^\s\pC\"'`$]+$", "an absolute path or a pattern of one, without blanks, quotes or $")
    plain = re.match(r"[^.^?*+|()\[\]{}\\]*", pattern).text
    rest = pattern[len(plain):]
    base = plain if not rest or rest.startswith("(/") else plain[:plain.rfind("/")]
    base = base.rstrip("/")
    if base.count("/") < 2 or "//" in base or "/../" in base + "/" or "/./" in base + "/":
        fail("pattern %r: it must begin with two directories, such as /srv/www, as everything below them is labelled again" % pattern)
    return base

def context(h, pattern, type):
    """Gives files a type, and labels those that are there.

    The rule is for what the pattern covers, also for what comes later: a new file
    gets the type of its directory. A rule of the policy for the same pattern is
    overruled and stays. A run finds files that have another label, such as those
    that were moved there, and labels them again.

    Args:
      h (host): the host.
      pattern (string): a regular expression for whole paths, as in semanage
        fcontext: "/srv/www(/.*)?" is the directory and all in it. In front of its
        first special character there must be two directories at least.
      type (string): the type, such as httpd_sys_content_t.

    Returns:
      bool: whether something changed.

    Fails:
      When SELinux is off, or a value cannot be one. With exit_code when the policy
      has no such type.

    Example:
      context(h, "/srv/www(/.*)?", "httpd_sys_content_t")
      context(h, "/srv/www/uploads(/.*)?", "httpd_sys_rw_content_t")
    """
    _type(type)
    return _files(h, [pattern, type, _base(pattern)])

def no_context(h, pattern):
    """Takes a rule of context() away, and gives files their usual labels.

    A rule of the policy stays.

    Args:
      h (host): the host.
      pattern (string): the pattern that context() got.

    Returns:
      bool: whether something changed.

    Fails:
      When SELinux is off, or the pattern cannot be one.

    Example:
      no_context(h, "/srv/www(/.*)?")
    """
    return _files(h, [pattern, "", _base(pattern)])

def _port(port, protocol):
    """Refuses what is not a port or a protocol."""
    if type(port) != "int" or port < 1 or port > 65535:
        fail("port %r: want a number from 1 to 65535" % (port,))
    if protocol not in ("tcp", "udp"):
        fail("protocol %r: want tcp or udp" % (protocol,))
    return [protocol, str(port)]

def port(h, port, type, protocol = "tcp", replace = False):
    """Lets the services of a type listen on a port.

    semanage port -l lists the types with their ports: http_port_t is for web
    servers, ssh_port_t for sshd.

    Args:
      h (host): the host.
      port (int): the port.
      type (string): the type of the port.
      protocol (string): tcp or udp.
      replace (bool): take the port from the type that the policy gives it. The
        service that it was for cannot listen there any more.

    Returns:
      bool: whether something changed.

    Fails:
      When SELinux is off, or a value cannot be one. With precondition when the port
      has another type, without replace.

    Example:
      port(h, 8444, "http_port_t")
    """
    _type(type)
    return _ports(h, _port(port, protocol) + [type, "yes" if replace else "no"])

def no_port(h, port, protocol = "tcp"):
    """Takes a port of port() away again.

    A port that the policy gives to a type goes back to it.

    Args:
      h (host): the host.
      port (int): the port.
      protocol (string): tcp or udp.

    Returns:
      bool: whether something changed.

    Fails:
      When SELinux is off, or the port cannot be one.

    Example:
      no_port(h, 8444)
    """
    return _ports(h, _port(port, protocol) + ["", "no"])
