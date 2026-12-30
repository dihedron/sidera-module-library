"""Virtual environments of Python, with the packages of an application.

Each package has an exact version, and in a file of requirements its hash too, so that
every host gets the same. pip runs as the account that the environment belongs to,
never as root. The Python of the system is left alone: its packages come with
pkg.package.

  environment(h, path = "/srv/shop/venv", user = "shop", requirements = "shop/requirements.txt")
"""

load("@op//cmd", "cmd")
load("@op//file", "file")
load("@op//local", "local")
load("@op//pkg", "pkg")

REQUIRES = requires(sidera = "[0.18.0,)")

# python is the one of an environment
TOOLS = tools(provides = provides(packages = ["python3", "python3-venv"], tools = ["python", "python3"]))

# a line of a file of requirements, once its parts are on one line
_LINE = r"([A-Za-z0-9][A-Za-z0-9._-]*)(\[[A-Za-z0-9._, -]+\])? *== *([A-Za-z0-9][A-Za-z0-9.!+_-]*)( *;[^#\\]*?)?(( +--hash=sha(256:[0-9a-f]{64}|384:[0-9a-f]{96}|512:[0-9a-f]{128}))*)$"

def exact(where, text, hashes):
    """Checks the text of a file of requirements, and leaves the comments out.

    For modules that install packages, such as python-uv.

    Args:
      where (string): the name of the file, for the messages.
      text (string): what is in it.
      hashes (bool): whether each package must have a hash.

    Returns:
      string: the packages, each on one line with its hashes.

    Fails:
      When a line is anything else than a package with an exact version, or has no hash.

    Example:
      exact("requirements.txt", "gunicorn==23.0.0  # the server", False)
    """
    lines = []
    for line in re.sub(r"\\\r?\n", " ", text).split("\n"):
        line = re.sub(r"(^|\s)#.*$", "", line).strip()
        if not line:
            continue
        if line.startswith("-"):
            fail("%s: %r: options are not allowed; index is an argument of environment()" % (where, line))
        m = re.match(_LINE, re.sub(r"\s+", " ", line))
        if not m:
            fail("%s: %r: want NAME==VERSION, with an exact version" % (where, line))
        if hashes and not m.groups[4]:
            fail("%s: %s has no --hash: pip-compile --generate-hashes writes them, and hashes = False does without" % (where, m.groups[0]))
        lines.append(m.text)
    return "\n".join(lines)

def environment(h, path, user, requirements = "", packages = [], hashes = True, build = False, index = "", index_user = "", index_password = None, timeout = "30m"):
    """Makes sure that a virtual environment has these packages, and no others.

    What the packages need is installed too; what neither they need nor the course names
    is removed. If nothing changed since the last run, the index is not asked. After an
    upgrade of the Python of the system, the environment is made again.

    Args:
      h (host): the host.
      path (string): the full path of the environment. If only root can make it, it is
        made for the account. Its parent must be there.
      user (string): the account that it belongs to, and that pip runs as.
      requirements (path): a file of the project with the packages, each as
        NAME==VERSION, as pip-compile and uv pip compile write it.
      packages (list[string]): the packages, in place of a file, such as
        "gunicorn==23.0.0". What they need can come in another version each time.
      hashes (bool): every package of the file must have its hash, and what is
        downloaded must have it. The file then names all packages.
      build (bool): allow packages that have no wheel for the host. Building one runs its
        code, and may need a compiler.
      index (string): an index in place of that of pip, such as
        https://pypi.example.org/simple.
      index_user (string): its user.
      index_password (secret): the password or token that goes with it.
      timeout (string): how long it may take.

    Returns:
      bool: whether something changed.

    Fails:
      When a value cannot be one, or a package has no exact version or no hash. With
      precondition when path is something else. With exit_code when pip fails: the
      environment then has what it had, as pip installs once it has everything.

    Example:
      environment(h, path = "/srv/shop/venv", user = "shop", requirements = "shop/requirements.txt")
      environment(h, path = "/opt/tool", user = "tool", packages = ["httpie==3.2.4"])
    """
    if not re.match(r"(/[A-Za-z0-9_@%+.=,-]+)+$", path) or [p for p in path.split("/") if p in (".", "..")]:
        fail("path %r: want a full path, without blanks, colons, .. or a / at the end" % path)
    if not re.match(r"[A-Za-z_][A-Za-z0-9_.-]{0,31}$", user) or user == "root":
        fail("user %r: want the account that the environment belongs to, and not root" % user)
    if bool(requirements) == bool(packages):
        fail("want requirements, a file of the project, or packages, a list")
    if index and not re.match(r"https://[A-Za-z0-9][A-Za-z0-9.:-]*(/[A-Za-z0-9._~%+/=-]*)?$", index):
        fail("index %r: want an https address; its user goes in index_user" % index)
    if bool(index_user) != (index_password != None) or (index_user and not index):
        fail("index_user and index_password go together, and with index")
    if requirements:
        text = exact(requirements, local.read(src = requirements).out.content, hashes)
        if not text:
            fail("%s: names no package" % requirements)
    else:
        hashes = False
        text = "\n".join([exact("packages", p, False) for p in packages])

    become = False if user == h.user else user
    look = cmd.query(h, src = "python-pip/scripts/look.sh", args = [path], _become = become).out.stdout.split()
    changed = False
    if "missing" in look:
        apt = "debian" in cmd.query(h, script = "sed -n 's/^ID\\(_LIKE\\)*=//p' /etc/os-release").out.stdout
        for name in ["python3"] + (["python3-venv"] if apt else []):
            changed = pkg.package(h, name = name, _become = True, _timeout = "10m").changed or changed
    if look[0] == "root":
        changed = file.directory(h, path = path, owner = user, _become = True).changed or changed
    return cmd.ensure(
        h,
        src = "python-pip/scripts/environment.sh",
        args = [path, text, "yes" if hashes else "no", "yes" if build else "no", index, index_user],
        secret_env = {"PASSWORD": index_password} if index_user else {},
        _become = become,
        _timeout = timeout,
    ).changed or changed
