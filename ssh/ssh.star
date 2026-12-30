"""The keys of other hosts that the programs of a host trust.

A program that connects with SSH, such as Git or rsync, asks whether the key of the
other side is right, and without somebody to answer it gives up. This gives it the
keys beforehand. They are in the course: nothing asks the other side for its key, as
whoever sits in between would give their own.

The keys of the hosts that sidera itself signs in to are in the fleet.

  known_host(h, "git.example.org", ["ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAI..."])
"""

load("@op//cmd", "cmd")

REQUIRES = requires(sidera = "[0.18.0,)")

TOOLS = tools(
    required = ["sort", "ssh-keygen"],
    # of the systems that have them
    optional = ["getent", "restorecon"],
)

def _run(h, name, port, user, keys):
    """Runs the script, for all accounts or as the one whose file it is."""
    if not re.match(r"[A-Za-z0-9_]([A-Za-z0-9._-]*[A-Za-z0-9_])?$|[0-9A-Fa-f:.]+$", name):
        fail("name %r: want the name or the address of one host" % name)
    if type(port) != "int" or port < 1 or port > 65535:
        fail("port %r: want a number from 1 to 65535" % (port,))
    if user and not re.match(r"[A-Za-z_][A-Za-z0-9_.-]{0,31}$", user):
        fail("user %r is not the name of an account" % user)
    name = name.lower()
    entry = name if port == 22 else "[%s]:%d" % (name, port)
    become = True
    if user:
        become = False if user == h.user else user
    env, secret_env = {}, {}
    if type(keys) == "secret":
        secret_env["KEYS"] = keys
    else:
        env["KEYS"] = "\n".join(keys)
    return cmd.ensure(
        h,
        src = "ssh/scripts/known_hosts.sh",
        args = ["own" if user else "/etc/ssh/ssh_known_hosts", entry],
        env = env,
        secret_env = secret_env,
        _become = become,
    ).changed

def known_host(h, name, keys, port = 22, user = ""):
    """Gives a host the keys of another one, and takes others for it away.

    ssh-keyscan NAME prints the keys of a host, without the name that is in front.
    Compare them with what its owner publishes before they go in the course.

    Args:
      h (host): the host whose programs connect.
      name (string): the name or address that they connect to, as they write it.
      keys (list[string]): all public keys of that host, such as "ssh-ed25519 AAAA...", or
        a secret with one on each line. One that is not here does not count any
        longer.
      port (int): the port that they connect to.
      user (string): only for this account, in its ~/.ssh/known_hosts. Without it, for
        all accounts, in /etc/ssh/ssh_known_hosts, which needs root.

    Returns:
      bool: whether something changed.

    Fails:
      When a value cannot be one. With precondition when a line with a pattern, such
      as *.example.org, gives the host other keys.

    Example:
      known_host(h, "git.example.org", ["ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAI..."], user = "shop")
    """
    if type(keys) != "secret":
        if type(keys) != "list" or not keys:
            fail("keys: want a list with at least one key; no_known_host() removes them")
        for k in keys:
            if type(k) != "string" or not re.match(r"[a-z][a-z0-9@.-]+ AAAA[A-Za-z0-9+/]+=*( [ -~]*)?$", k):
                fail('keys: %r: want a type and a key, such as "ssh-ed25519 AAAA...", without the name of the host' % (k,))
    return _run(h, name, port, user, keys)

def no_known_host(h, name, port = 22, user = ""):
    """Takes all keys of another host away.

    Args:
      h (host): the host whose programs connect.
      name (string): the name or address of the other host.
      port (int): its port.
      user (string): the account that known_host() got, or none for all accounts.

    Returns:
      bool: whether something changed.

    Fails:
      As known_host().

    Example:
      no_known_host(h, "old-git.example.org")
    """
    return _run(h, name, port, user, [])
