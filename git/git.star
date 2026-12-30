"""A checkout of a Git repository on a host.

Git runs as the account that the files belong to, never as root: a repository can name
programs that Git starts. Hooks are off, and a change that was made on the host is
not lost unless the course says so.

  checkout(h, url = "https://github.com/example/shop.git", dest = "/srv/shop", ref = "v2.4.1", user = "shop")

file.tree sends a directory of the project instead, and the host then needs neither Git
nor a way to the repository.
"""

load("@op//cmd", "cmd")
load("@op//file", "file")
load("@op//pkg", "pkg")

REQUIRES = requires(sidera = "[0.18.0,)")

TOOLS = tools(
    required = ["grep"],
    # Git starts it for an ssh address
    optional = ["ssh"],
    provides = provides(packages = ["git", "openssh-client", "openssh-clients"], tools = ["git"]),
)

# What checkout() returns: whether something changed, the commit before, or nothing if
# there was none, and the commit now, which in a simulation is still the one before.
Checkout = record("Checkout", changed = "bool", before = "string", after = "string")

def _server(url):
    """Gives the kind of an address, and its server as known_hosts names it."""
    m = re.match(r"(https|ssh)://([A-Za-z_][A-Za-z0-9._-]*@)?([A-Za-z0-9][A-Za-z0-9.-]*)(:[0-9]+)?/[A-Za-z0-9._~%+/=,-]+$", url)
    if not m:
        fail("url %r: want https://SERVER/PATH, or ssh://USER@SERVER/PATH in place of USER@SERVER:PATH" % url)
    kind, account, server, port = m.groups
    if kind == "https" and account:
        fail("url %r: a user goes in token_user, and a token in token" % url)
    server = server.lower()
    return kind, server if port in (None, "", ":22") else "[%s]%s" % (server, port)

def _install(h, missing):
    """Installs what the host does not have of git and ssh."""
    changed = False
    for tool in missing:
        name = tool
        if tool == "ssh":
            like = cmd.query(h, script = "sed -n 's/^ID\\(_LIKE\\)*=//p' /etc/os-release").out.stdout
            name = "openssh-clients" if "rhel" in like or "fedora" in like else "openssh-client"
        changed = pkg.package(h, name = name, _become = True, _timeout = "10m").changed or changed
    return changed

def checkout(h, url, dest, ref, user, token = None, token_user = "git", ssh_key = None, host_keys = [], discard = False, submodules = False, timeout = "30m"):
    """Makes a directory a checkout of a tag, a commit or a branch.

    With a branch, each run takes its newest commit, so what a run does depends on the
    day. A tag can be moved too. Only a commit always is the same.

    Files that Git does not track stay. Git is installed if it is missing, and so is ssh
    for an ssh address.

    Args:
      h (host): the host.
      url (string): the repository, https://SERVER/PATH or ssh://USER@SERVER/PATH.
      dest (string): the full path of the directory. If only root can make it, it is
        made for the account. Its parent must be there.
      ref (string): a tag, a branch, or all characters of a commit. If a tag and a
        branch have the same name, write refs/tags/NAME or refs/heads/NAME.
      user (string): the account that the files belong to, and that Git runs as.
      token (secret): the token or password for an https address.
      token_user (string): the user that goes with the token. Most servers take any;
        a deploy token of GitLab has its own.
      ssh_key (secret): the private key for an ssh address. Without it, ssh takes what
        the account has.
      host_keys (list[string]): the public keys of the server, such as
        "ssh-ed25519 AAAA...". An ssh address needs them: they are not fetched.
      discard (bool): throw changes away that were made on the host to files that Git
        tracks, and leave commits behind that were made there.
      submodules (bool): take the submodules too, from the same kinds of address. Token
        and keys are for the server of url only.
      timeout (string): how long it may take.

    Returns:
      Checkout: whether something changed, and the commit before and after.

    Fails:
      When a value cannot be one. With precondition when files were changed on the
      host, or dest is something else than a checkout of url. With not_found when there
      is no such ref, and unavailable when the repository cannot be read.

    Example:
      c = checkout(h, url = "ssh://git@git.example.org/shop.git", dest = "/srv/shop",
          ref = "main", user = "shop", ssh_key = secret("env:DEPLOY_KEY"),
          host_keys = ["ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAI..."])
      if c.changed:
          service.restart(h, name = "shop", _become = True)
    """
    kind, server = _server(url)
    if not re.match(r"(/[A-Za-z0-9_@%+.:=,-]+)+$", dest) or [p for p in dest.split("/") if p in (".", "..")]:
        fail("dest %r: want a full path, without blanks, .. or a / at the end" % dest)
    if not re.match(r"[A-Za-z0-9_][A-Za-z0-9_./+@-]*$", ref) or ".." in ref:
        fail("ref %r: want a tag, a branch or a commit" % ref)
    if not re.match(r"[A-Za-z_][A-Za-z0-9_.-]{0,31}$", user) or user == "root":
        fail("user %r: want the account that the files belong to, and not root" % user)
    if not re.match(r"[!-~]+$", token_user):
        fail("token_user %r: want characters of ASCII without blanks" % token_user)
    for k in host_keys:
        if not re.match(r"[a-z][a-z0-9@.-]+ AAAA[A-Za-z0-9+/]+=*( [ -~]*)?$", k):
            fail('host_keys: %r: want a type and a key, such as "ssh-ed25519 AAAA...", without the name of the server' % k)
    if kind == "https" and (ssh_key != None or host_keys):
        fail("url %r: ssh_key and host_keys are for an ssh address" % url)
    if kind == "ssh" and token != None:
        fail("url %r: a token is for an https address" % url)
    if kind == "ssh" and not host_keys:
        fail("url %r: want host_keys, the public keys of %s: a key is never taken on trust" % (url, server))

    become = False if user == h.user else user
    look = lambda: cmd.query(h, src = "git/scripts/look.sh", args = [dest, "git"] + (["ssh"] if kind == "ssh" else []), _become = become).out.stdout.split()
    before, how, missing = (lambda w: (w[0], w[1], w[2:]))(look())
    changed = _install(h, missing)
    if how == "root":
        changed = file.directory(h, path = dest, owner = user, _become = True).changed or changed
    env, secret_env = {"NAME": token_user, "HOSTS": "\n".join(["%s %s" % (server, k) for k in host_keys])}, {}
    if token != None:
        secret_env["TOKEN"] = token
    if ssh_key != None:
        secret_env["KEY"] = ssh_key
    changed = cmd.ensure(
        h,
        src = "git/scripts/checkout.sh",
        args = [url, dest, ref, "yes" if discard else "no", "yes" if submodules else "no"],
        env = env,
        secret_env = secret_env,
        _become = become,
        _timeout = timeout,
    ).changed or changed
    after = look()[0] if changed else before
    return Checkout(changed = changed, before = "" if before == "none" else before, after = "" if after == "none" else after)
