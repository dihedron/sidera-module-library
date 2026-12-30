"""Python with uv: projects with a uv.lock, environments and tools.

uv is one program that installs packages and, where a course asks for it, Python
itself. The functions install it if the host does not have it, from its release and
against a checksum that is in this module. Everything of an account is done as that
account, never as root.

  project(h, path = "/srv/shop", user = "shop", python = "3.13")
  environment(h, path = "/srv/shop/venv", user = "shop", requirements = "shop/requirements.txt")
  tool(h, "httpie", "3.2.4")

python-pip does the second one with the pip of the host.
"""

load("@op//cmd", "cmd")
load("@op//file", "file")
load("@op//local", "local")
load("@op//pkg", "pkg")
load("//python-pip/pip.star", "exact")

REQUIRES = requires(sidera = "[0.18.0,)")

TOOLS = tools(
    required = ["find", "grep", "uname"],
    # python is the one of an environment
    provides = provides(packages = ["tar"], tools = ["python", "uv"]),
)

# The version of uv that is installed where none is, and the oldest that will do.
UV = "0.14.0"

# The checksums of its archives, by architecture, as uname -m says it.
UV_SHA256 = {
    "aarch64": "b2e6fd5c9810c7a510850c23d53b673c46c38cbdf88c20c20a4e2f2fcc6c699c",
    "x86_64": "faea6f7a44be208b108a0356a889cad02491e558920276c8622cf8c9d2caca08",
}

def _check(kind, value, pattern, words):
    """Refuses a value that does not look as it must."""
    if type(value) != "string" or not re.match(pattern, value):
        fail("%s %r: want %s" % (kind, value, words))

def _place(path, user):
    """Refuses a path or an account that cannot be one."""
    _check("path", path, r"(/[A-Za-z0-9_@%+.=,-]+)+$", "a full path, without blanks, colons or a / at the end")
    if [p for p in path.split("/") if p in (".", "..")]:
        fail("path %r: want one without . and .." % path)
    _check("user", user, r"[A-Za-z_][A-Za-z0-9_.-]{0,31}$", "the name of an account")
    if user == "root":
        fail("user: want the account that the files belong to, and not root")

def _python(python):
    """Refuses what is not a version of Python."""
    if python:
        _check("python", python, r"3\.[0-9]+(\.[0-9]+)?$", 'a version, such as "3.13"')

def _install(h, version, sha256, path):
    """Installs uv if need be; gives whether it did, and who can make the path."""
    said = cmd.query(h, src = "python-uv/scripts/look.sh", args = [path] if path else [], _become = False).out.stdout.split()
    have, machine, whose, how = said[:4]
    if have != "none" and (have == version if version else _numbers(have) >= _numbers(UV)):
        return False, how
    if have != "none" and whose == "other" and not version:
        fail("%s: has uv %s, which this module did not install, and %s is the oldest that will do: update it, or call uv() with a version" % (h.name, have, UV))
    version, sums = version or UV, sha256 or UV_SHA256
    if machine not in sums:
        fail("%s: no checksum of uv %s for %s" % (h.name, version, machine))
    archive = "/opt/uv/uv-%s.tar.gz" % version
    if "tar" in said:
        pkg.package(h, name = "tar", _become = True, _timeout = "10m")
    file.directory(h, path = "/opt/uv", mode = "0755", owner = "root", _become = True)
    file.download(
        h,
        url = "https://github.com/astral-sh/uv/releases/download/%s/uv-%s-unknown-linux-musl.tar.gz" % (version, machine),
        sha256 = sums[machine],
        dest = archive,
        _become = True,
        _timeout = "10m",
    )
    file.unpack(h, host_src = archive, dest = "/opt/uv/" + version, creates = "/opt/uv/%s/uv" % version, strip = 1, _become = True)
    file.link(h, path = "/usr/local/bin/uv", target = "/opt/uv/%s/uv" % version, force = whose == "other" and have != "none", _become = True)
    file.absent(h, path = archive, _become = True)
    return True, how

def _numbers(version):
    """The numbers of a version, to compare it."""
    return [int(n) for n in re.match(r"[0-9.]*[0-9]", version).text.split(".")]

def uv(h, version = "", sha256 = {}):
    """Makes sure that a host has uv.

    The other functions do so too: call this one for a certain version. The controller
    downloads it, so the host needs no way to GitHub. It goes to /opt/uv, and
    /usr/local/bin/uv is a link to it.

    Args:
      h (host): the host.
      version (string): this version and no other, such as "0.14.1", also in place of
        one that somebody else put in /usr/local/bin. Without it, one that the host has
        stays if it is new enough.
      sha256 (map[string,string]): with another version than that of the module, the
        checksum of uv-ARCH-unknown-linux-musl.tar.gz by architecture, x86_64 or aarch64.

    Returns:
      bool: whether something changed.

    Fails:
      When the host has an older uv from elsewhere, or there is no checksum for it. With
      checksum when something else arrives.

    Example:
      uv(h)
      uv(h, version = "0.14.1", sha256 = {"x86_64": "3b1e..."})
    """
    if version:
        _check("version", version, r"[0-9]+\.[0-9]+\.[0-9]+$", 'a version, such as "0.14.1"')
        if _numbers(version) < _numbers(UV):
            fail("version %s: %s is the oldest that will do" % (version, UV))
        if version != UV and not sha256:
            fail("version %s: want its checksums in sha256" % version)
    elif sha256:
        fail("sha256 goes with a version")
    for machine, sum in sha256.items():
        _check("sha256 for " + machine, sum, r"[0-9a-f]{64}$", "64 characters, 0 to 9 and a to f")
    return _install(h, version, sha256, "")[0]

def project(h, path, user, src = "", python = "", groups = [], extras = [], build = False, index = "", index_user = "", index_password = None, timeout = "30m"):
    """Makes the environment of a project what its uv.lock says, in PATH/.venv.

    The project has pyproject.toml and uv.lock. uv.lock is never changed: run uv lock
    where you develop, and commit it. Packages that it does not name are removed. If
    the environment is right, nothing is asked of the network.

    Args:
      h (host): the host.
      path (string): the full path of the project, for example a checkout of git.star.
      user (string): the account that it belongs to, and that uv runs as.
      src (path): a directory of the sidera project from which pyproject.toml and
        uv.lock come. Without it they are on the host.
      python (string): a version of Python, such as "3.13". If the host does not have
        it, uv downloads it to the home of the account. Without it, the environment gets
        the Python of the host.
      groups (list[string]): groups of dependencies to install too. dev is one of them,
        and is otherwise left out.
      extras (list[string]): extras of the project to install too.
      build (bool): allow packages that have no wheel for the host. Building one runs
        its code, and may need a compiler. The project itself is always built.
      index (string): the name that pyproject.toml gives to an index that asks for a
        user.
      index_user (string): that user.
      index_password (secret): the password or token that goes with it.
      timeout (string): how long it may take.

    Returns:
      bool: whether something changed.

    Fails:
      When a value cannot be one. With precondition when the project has no uv.lock.
      With exit_code when uv fails, as it does when uv.lock does not fit pyproject.toml.

    Example:
      project(h, path = "/srv/shop", user = "shop", python = "3.13", extras = ["postgres"])
    """
    _place(path, user)
    _python(python)
    for name in groups + extras:
        _check("group or extra", name, r"[A-Za-z0-9]([A-Za-z0-9._-]*[A-Za-z0-9])?$", "a name")
    if index:
        _check("index", index, r"[A-Za-z0-9][A-Za-z0-9._-]*$", "the name that pyproject.toml gives to the index")
    if bool(index) != bool(index_user) or bool(index) != (index_password != None):
        fail("index, index_user and index_password go together")
    changed, how = _install(h, "", {}, path)
    become = False if user == h.user else user
    if src:
        if how == "root":
            changed = file.directory(h, path = path, owner = user, _become = True).changed or changed
        else:
            changed = file.directory(h, path = path, _become = become).changed or changed
        for name in ["pyproject.toml", "uv.lock"]:
            changed = file.copy(h, src = "%s/%s" % (src, name), dest = "%s/%s" % (path, name), _become = become).changed or changed
    return cmd.ensure(
        h,
        src = "python-uv/scripts/project.sh",
        args = [path, python, "yes" if build else "no", " ".join(groups), " ".join(extras), index, index_user],
        secret_env = {"PASSWORD": index_password} if index else {},
        _become = become,
        _timeout = timeout,
    ).changed or changed

def environment(h, path, user, requirements = "", packages = [], python = "", hashes = True, build = False, index = "", index_user = "", index_password = None, timeout = "30m"):
    """Makes sure that a virtual environment has these packages, and no others.

    As environment() of python-pip, with the same arguments and python. What the
    packages need is installed too; what neither they need nor the course names is
    removed. If nothing changed since the last run, the index is not asked. An
    environment that python-pip made can be taken over; its pip stays.

    Args:
      h (host): the host.
      path (string): the full path of the environment. If only root can make it, it is
        made for the account. Its parent must be there.
      user (string): the account that it belongs to, and that uv runs as.
      requirements (path): a file of the project with the packages, each as
        NAME==VERSION, as uv pip compile and uv export write it.
      packages (list[string]): the packages, in place of a file, such as
        "gunicorn==23.0.0". What they need can come in another version each time.
      python (string): a version of Python, such as "3.13". If the host does not have
        it, uv downloads it to the home of the account. Without it, the environment gets
        the Python of the host.
      hashes (bool): every package of the file must have its hash, and what is
        downloaded must have it. The file then names all packages.
      build (bool): allow packages that have no wheel for the host. Building one runs its
        code, and may need a compiler.
      index (string): an index in place of PyPI, such as https://pypi.example.org/simple.
      index_user (string): its user.
      index_password (secret): the password or token that goes with it.
      timeout (string): how long it may take.

    Returns:
      bool: whether something changed.

    Fails:
      When a value cannot be one, or a package has no exact version or no hash. With
      precondition when path is something else. With exit_code when uv fails: the
      environment then has what it had.

    Example:
      environment(h, path = "/srv/shop/venv", user = "shop", requirements = "shop/requirements.txt")
      environment(h, path = "/opt/tool", user = "tool", packages = ["httpie==3.2.4"], python = "3.13")
    """
    _place(path, user)
    _python(python)
    if bool(requirements) == bool(packages):
        fail("want requirements, a file of the project, or packages, a list")
    if index:
        _check("index", index, r"https://[A-Za-z0-9][A-Za-z0-9.:-]*(/[A-Za-z0-9._~%+/=-]*)?$", "an https address; its user goes in index_user")
    if bool(index_user) != (index_password != None) or (index_user and not index):
        fail("index_user and index_password go together, and with index")
    if requirements:
        text = exact(requirements, local.read(src = requirements).out.content, hashes)
        if not text:
            fail("%s: names no package" % requirements)
    else:
        hashes = False
        text = "\n".join([exact("packages", p, False) for p in packages])
    changed, how = _install(h, "", {}, path)
    if how == "root":
        changed = file.directory(h, path = path, owner = user, _become = True).changed or changed
    return cmd.ensure(
        h,
        src = "python-uv/scripts/environment.sh",
        args = [path, text, python, "yes" if hashes else "no", "yes" if build else "no", index, index_user],
        secret_env = {"PASSWORD": index_password} if index_user else {},
        _become = False if user == h.user else user,
        _timeout = timeout,
    ).changed or changed

def tool(h, name, version, python = "", timeout = "30m"):
    """Installs a program of Python for all accounts.

    Its commands go to /usr/local/bin, and its packages to an environment of its own in
    /opt/uv/tools. It is installed as root, so only from wheels, whose installation runs
    no code. What the tool needs comes in the versions of the day.

    Args:
      h (host): the host.
      name (string): the package, such as httpie.
      version (string): its exact version.
      python (string): a version of Python, such as "3.13". If the host does not have
        it, uv downloads it to /opt/uv/python. Without it, the tool gets the Python of
        the host.
      timeout (string): how long it may take.

    Returns:
      bool: whether something changed.

    Fails:
      When a value cannot be one. With exit_code when uv fails, as it does when a command
      of the same name is there already, or a package has no wheel for the host.

    Example:
      tool(h, "httpie", "3.2.4")
    """
    _check("name", name, r"[a-z0-9]([a-z0-9-]*[a-z0-9])?$", "the name of a package, in lower case and with - for _ and .")
    _check("version", version, r"[A-Za-z0-9][A-Za-z0-9.!+_-]*$", "an exact version")
    _python(python)
    changed, _ = _install(h, "", {}, "")
    return cmd.ensure(h, src = "python-uv/scripts/tool.sh", args = [name, version, python], _become = True, _timeout = timeout).changed or changed

def no_tool(h, name):
    """Removes a tool that tool() installed, with its commands.

    uv stays, and so does a Python that was downloaded.

    Args:
      h (host): the host.
      name (string): the package.

    Returns:
      bool: whether something changed.

    Fails:
      When the name cannot be one.

    Example:
      no_tool(h, "httpie")
    """
    _check("name", name, r"[a-z0-9]([a-z0-9-]*[a-z0-9])?$", "the name of a package, in lower case and with - for _ and .")
    return cmd.ensure(h, src = "python-uv/scripts/tool.sh", args = [name, "", ""], _become = True).changed
