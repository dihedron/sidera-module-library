"""What dnf and rpm can do on Enterprise Linux beyond installing packages.

A repository with its key, the keys that rpm trusts, packages that stay at their
version, a .rpm file of the project, and the streams of dnf modules. pkg.package
installs the packages themselves, and works on other systems too. All functions need
root: they take it, for a host whose user may become root.

  repository(h, name = "grafana", title = "Grafana", baseurl = "https://rpm.grafana.com", key = "keys/grafana.asc")
  pkg.package(h, name = "grafana", _become = True)
  lock(h, ["grafana"])
  stream(h, "postgresql", "16")
"""

load("@op//cmd", "cmd")
load("@op//file", "file")
load("@op//local", "local")
load("@op//pkg", "pkg")

REQUIRES = requires(sidera = "[0.18.0,)")

TOOLS = tools(
    # every Enterprise Linux has them
    optional = ["dnf", "grep", "rpm", "sort"],
    # for lock()
    provides = provides(packages = ["python3-dnf-plugin-versionlock"]),
)

# How each text must look, and the words that say so in an error. They go into the
# files of dnf and into scripts, so nothing else passes.
_PATTERNS = {
    "name": (r"[A-Za-z0-9][A-Za-z0-9_-]*$", "letters, digits, _ and -"),
    "title": (r"[^\s\pC][^\pC\n]*$", "a line of text"),
    "address": (r"https?://[A-Za-z0-9._:\[\]-]+(/[A-Za-z0-9._~%+/=:,?&$-]*)?$", "an http or https address without a user, a password or blanks"),
    "package": (r"[A-Za-z0-9_][A-Za-z0-9_+.-]*$", "the name of a package"),
    "version": (r"[A-Za-z0-9][A-Za-z0-9.+~^:_-]*$", "a version as rpm writes it, such as 2.3 or 2.3-4.el9"),
    "stream": (r"[A-Za-z0-9][A-Za-z0-9._+-]*$", "a stream, such as 16 or rhel9"),
    "user": (r"[!-~]+$", "characters of ASCII without blanks"),
}

def _check(kind, *values):
    """Refuses a value that does not look like its kind in _PATTERNS."""
    pattern, words = _PATTERNS[kind]
    for v in values:
        if type(v) != "string" or not re.match(pattern, v):
            fail("%s %r: it must be %s" % (kind, v, words))

def _paths(name):
    """The files of a repository on the host."""
    _check("name", name)
    return struct(repo = "/etc/yum.repos.d/%s.repo" % name, key = "/etc/pki/rpm-gpg/RPM-GPG-KEY-%s" % name)

def _public_key(src):
    """The text of a public key of the project; anything else is refused."""
    text = local.read(src = src).out.content
    if "PRIVATE KEY" in text:
        fail("%s holds a private key: give the public one" % src)
    if "-----BEGIN PGP PUBLIC KEY BLOCK-----" not in text:
        fail("%s is not a public key as text, which begins with BEGIN PGP PUBLIC KEY BLOCK" % src)
    return text

def repository(h, name, title, key, baseurl = "", metalink = "", user = "", password = None):
    """Makes sure that dnf knows a repository, whose packages have the right signature.

    It writes /etc/yum.repos.d/NAME.repo, and the key to
    /etc/pki/rpm-gpg/RPM-GPG-KEY-NAME. Then dnf asks the repository for its
    metadata, unless it has them. dnf gives the key to rpm with the first package
    that it installs from there; from then on rpm takes it for any package.

    The check of the signatures cannot be turned off. Whoever holds the key can
    become root on the host, as with any repository of packages: compare its
    fingerprint with the one that its owner publishes before you put the key in the
    project.

    Args:
      h (host): the host.
      name (string): the name of the repository and of its files: letters, digits, _
        and -.
      title (string): what dnf calls it when it speaks to people.
      key (path): the public key, a file of the project, as text; it may hold
        several.
      baseurl (string): where it is. dnf fills in $releasever and $basearch.
      metalink (string): instead of baseurl, the address of a list of mirrors.
      user (string): the name for a repository that asks for one. Its address must
        be https.
      password (optional[secret]): its password. Only root can read the file then,
        and other users of the host cannot use dnf at all, not even to search.

    Returns:
      bool: whether something changed.

    Fails:
      When a value cannot be in such a file, the key is not a public key as text,
      not exactly one of baseurl and metalink is given, or only one of user and
      password. With exit_code when the repository does not answer.

    Example:
      repository(h, name = "grafana", title = "Grafana", baseurl = "https://rpm.grafana.com", key = "keys/grafana.asc")
      repository(h, name = "shop", title = "Our shop", baseurl = "https://rpm.example.com/el$releasever/$basearch", key = "keys/shop.asc", user = "web", password = secret("env:RPM_PASSWORD"))
    """
    p = _paths(name)
    _check("title", title)
    if bool(baseurl) == bool(metalink):
        fail("%s: give baseurl or metalink, and not both" % name)
    _check("address", baseurl or metalink)
    if bool(user) != (password != None):
        fail("%s: user and password go together" % name)
    if user:
        _check("user", user)
        if type(password) != "secret":
            fail("%s: password must be a secret, such as secret(\"env:RPM_PASSWORD\")" % name)
        if not (baseurl or metalink).startswith("https://"):
            fail("%s: %s would send the password in the clear: use https" % (name, baseurl or metalink))
    _public_key(key)

    text = template.render(src = "redhat/templates/repository.repo", name = name, title = title, baseurl = baseurl, metalink = metalink, key = p.key, user = user, password = password if user else "")
    changed = [
        file.copy(h, src = key, dest = p.key, mode = "0644", owner = "root", group = "root", _become = True).changed,
        # dnf takes a key that rpm has for the one in the file, also when its owner
        # has extended it since
        _trust(h, "update", key),
        file.content(h, path = p.repo, mode = "0600" if user else "0644", owner = "root", group = "root", _become = True, **({"secret_data": text} if user else {"data": text})).changed,
        cmd.ensure(h, src = "redhat/scripts/refresh.sh", args = [name], _become = True, _timeout = "10m").changed,
    ]
    return any(changed)

def no_repository(h, name):
    """Makes sure that dnf does not know a repository of repository().

    Its file goes, and the file of its key. Packages that came from it stay, and get
    no updates any more. rpm still trusts the key, if dnf gave it that: no_key()
    changes that.

    Args:
      h (host): the host.
      name (string): the name that repository() got.

    Returns:
      bool: whether something changed.

    Fails:
      When the name cannot be one.

    Example:
      no_repository(h, "grafana")
      no_key(h, "keys/grafana.asc")
    """
    p = _paths(name)
    return any([file.absent(h, path = f, _become = True).changed for f in [p.repo, p.key]])

def _trust(h, state, src):
    """Has rpm trust a key or not, or update one that it trusts already."""
    return cmd.ensure(h, src = "redhat/scripts/key.sh", args = [state], env = {"KEY": _public_key(src)}, _become = True).changed

def key(h, src):
    """Makes sure that rpm trusts a public key, for packages from anywhere.

    A repository needs no key(), as repository() has its own. rpm() does. When the
    owner has extended the life of a key, the new file takes the place of the old one.

    Args:
      h (host): the host.
      src (path): the public key, a file of the project, as text; it may hold
        several.

    Returns:
      bool: whether something changed.

    Fails:
      When the file is not a public key as text. With invalid_argument when rpm
      cannot read it: older versions do not know every kind of key.

    Example:
      key(h, "keys/shop.asc")
    """
    return _trust(h, "import", src)

def no_key(h, src):
    """Makes sure that rpm does not trust a public key.

    Packages that it signed stay installed. A repository that still names the key
    brings it back with the next package.

    Args:
      h (host): the host.
      src (path): the public key, the file that key() or repository() got.

    Returns:
      bool: whether something changed.

    Fails:
      As key().

    Example:
      no_key(h, "keys/shop.asc")
    """
    return _trust(h, "remove", src)

def lock(h, names):
    """Makes sure that dnf leaves packages at the version that they have.

    It installs dnf's plugin versionlock. A package that was changed since it was
    locked, with rpm or after unlock(), is locked at the version that it has now.

    Args:
      h (host): the host.
      names (list[string]): the packages, which must be installed. Other locks stay.

    Returns:
      bool: whether something changed.

    Fails:
      With precondition when a package is not installed.

    Example:
      lock(h, ["postgresql17-server"])
    """
    _check("package", *names)
    if not names:
        return False
    plugin = pkg.package(h, name = "python3-dnf-plugin-versionlock", _become = True, _timeout = "10m").changed
    return cmd.ensure(h, src = "redhat/scripts/lock.sh", args = names, _become = True, _timeout = "5m").changed or plugin

def unlock(h, names):
    """Makes sure that dnf may change packages again.

    Args:
      h (host): the host.
      names (list[string]): the packages.

    Returns:
      bool: whether something changed.

    Example:
      unlock(h, ["postgresql17-server"])
      pkg.package(h, name = "postgresql17-server", state = "latest", _become = True)
      lock(h, ["postgresql17-server"])
    """
    _check("package", *names)
    return bool(names) and cmd.ensure(h, src = "redhat/scripts/unlock.sh", args = names, _become = True, _timeout = "5m").changed

def rpm(h, src, package, version):
    """Makes sure that a package from a file of the project is installed.

    dnf installs what it depends on from the repositories. The file is sent only
    when the host has another version, or none; it may be an older one. It must have
    a signature of a key that rpm trusts: see key().

    Args:
      h (host): the host.
      src (path): the .rpm, a file of the project.
      package (string): the name of the package in it.
      version (string): its version, with or without the release: "1.4.2" accepts any
        release of it that is installed already, "1.4.2-3.el9" only that one.

    Returns:
      bool: whether something changed.

    Fails:
      With precondition when the file has another package or version. With exit_code
      when dnf cannot install it: without a signature, with one of an unknown key,
      or when the package is locked.

    Example:
      key(h, "keys/shop.asc")
      rpm(h, src = "dist/shop-1.4.2-1.x86_64.rpm", package = "shop", version = "1.4.2-1")
    """
    _check("package", package)
    _check("version", version)
    has = cmd.query(h, script = """rpm -q --qf '%{VERSION}\\n%{VERSION}-%{RELEASE}\\n%{EPOCHNUM}:%{VERSION}-%{RELEASE}\\n' "$1" """, args = [package], ok_codes = [0, 1]).out
    if has.exit_code == 0 and version in has.stdout.split("\n"):
        return False
    at = file.tempdir(h, _become = True).out.path + "/package.rpm"
    file.copy(h, src = src, dest = at, _become = True)
    cmd.ensure(h, src = "redhat/scripts/rpm.sh", args = [at, package, version], _become = True, _timeout = "10m")
    # a simulation does not get as far as asking
    return True

def stream(h, name, stream, switch = False):
    """Chooses the stream of a dnf module, from which its packages come.

    It installs nothing: pkg.package does, afterwards. dnf module list shows the
    modules and their streams. Enterprise Linux 9 has them, 10 does not.

    Args:
      h (host): the host.
      name (string): the module, such as postgresql.
      stream (string): the stream, such as "16".
      switch (bool): go from another stream to this one. dnf then upgrades or
        downgrades the packages that are installed; the data of the application may
        need more than that.

    Returns:
      bool: whether something changed.

    Fails:
      On a system without streams. With precondition when another stream is on, without
      switch, and with exit_code when there is no such stream.

    Example:
      stream(h, "postgresql", "16")
      pkg.package(h, name = "postgresql-server", _become = True)
    """
    _check("name", name)
    _check("stream", stream)
    return _stream(h, [name, stream, "yes" if switch else "no"])

def no_stream(h, name):
    """Chooses no stream of a dnf module, as on a new system.

    Packages that are installed stay.

    Args:
      h (host): the host.
      name (string): the module.

    Returns:
      bool: whether something changed.

    Fails:
      On a system without streams.

    Example:
      no_stream(h, "postgresql")
    """
    _check("name", name)
    return _stream(h, [name, "", "no"])

def _stream(h, args):
    """Runs the script for streams, on a system that has them."""
    major = cmd.query(h, script = "rpm -E '%{?rhel}'").out.stdout.strip()
    if major not in ("8", "9"):
        fail("%s: Enterprise Linux 8 and 9 have streams of dnf, and this is %s" % (h.name, major or "another system"))
    return cmd.ensure(h, src = "redhat/scripts/stream.sh", args = args, _become = True, _timeout = "10m").changed
