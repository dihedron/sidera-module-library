"""What apt can do on Debian and Ubuntu beyond installing packages.

A repository with its key, packages that stay at their version, answers to the
questions that a package asks, a .deb file of the project, and the packages that
nothing needs any more. pkg.package installs the packages themselves, and works on
other systems too. All functions need root: they take it, for a host whose user may
become root.

  repository(h, name = "postgresql", uris = ["https://apt.postgresql.org/pub/repos/apt"], suites = ["trixie-pgdg"], key = "keys/postgresql.asc")
  pkg.package(h, name = "postgresql-17", _become = True)
  hold(h, ["postgresql-17"])
"""

load("@op//cmd", "cmd")
load("@op//file", "file")
load("@op//local", "local")

REQUIRES = requires(sidera = "[0.18.0,)")

TOOLS = tools(
    # of apt, dpkg, debconf and coreutils, which every Debian and Ubuntu has
    optional = ["apt-get", "apt-mark", "base64", "debconf-communicate", "debconf-set-selections", "dpkg", "dpkg-deb", "dpkg-query", "grep", "wc"],
)

# How each text must look, and the words that say so in an error. They go into the
# files of apt and into scripts, so nothing else passes.
_PATTERNS = {
    "name": (r"[A-Za-z0-9][A-Za-z0-9_-]*$", "letters, digits, _ and -"),
    "uri": (r"https?://[A-Za-z0-9._:\[\]-]+(/[A-Za-z0-9._~%+/=:,-]*)?$", "an http or https address without a user, a password, a query or blanks"),
    "suite": (r"[A-Za-z0-9./][A-Za-z0-9._/~+-]*$", "the name of a release, such as trixie, or a directory that ends with /"),
    "component": (r"[A-Za-z0-9][A-Za-z0-9._/~+-]*$", "a name such as main"),
    "architecture": (r"[a-z0-9][a-z0-9-]*$", "a name such as amd64"),
    "type": (r"deb(-src)?$", "deb or deb-src"),
    "package": (r"[a-z0-9][a-z0-9+.-]*(:[a-z0-9][a-z0-9-]*)?$", "the name of a package"),
    "version": (r"[0-9][A-Za-z0-9.+~:-]*$", "a version as dpkg writes it, such as 1:2.3-4"),
    "question": (r"[A-Za-z0-9][A-Za-z0-9+._/-]*$", "the name of a question, such as postfix/mailname"),
    "user": (r"[!-~]+$", "characters of ASCII without blanks"),
}

# How many days before the end of a key repository() warns.
_WARN_DAYS = 30

def _check(kind, *values):
    """Refuses a value that does not look like its kind in _PATTERNS."""
    pattern, words = _PATTERNS[kind]
    for v in values:
        if type(v) != "string" or not re.match(pattern, v):
            fail("%s %r: it must be %s" % (kind, v, words))

def _paths(name):
    """The files of a repository on the host."""
    _check("name", name)
    return struct(
        sources = "/etc/apt/sources.list.d/%s.sources" % name,
        key = "/etc/apt/keyrings/%s.asc" % name,
        auth = "/etc/apt/auth.conf.d/%s.conf" % name,
    )

def _public_key(src):
    """Refuses a file of the project that is not a public key as text."""
    text = local.read(src = src).out.content
    if "PRIVATE KEY" in text:
        fail("%s holds a private key: give the public one" % src)
    if "-----BEGIN PGP PUBLIC KEY BLOCK-----" not in text:
        fail("%s is not a public key as text, which begins with BEGIN PGP PUBLIC KEY BLOCK. From a binary one: gpg --no-default-keyring --keyring ./FILE --export --armor" % src)

def _warn_of_end(h, name, path):
    """Warns when the key of a repository ends soon, or did: apt then refuses it."""
    until, now = cmd.query(h, src = "debian/scripts/expiry.sh", args = [path]).out.stdout.split()
    if until in ["never", "unknown"]:
        return
    days = (int(until) - int(now)) // 86400
    if days < 0:
        log.warn("%s: the key of the repository %s has expired: get the new one from its owner" % (h.name, name))
    elif days < _WARN_DAYS:
        log.warn("%s: the key of the repository %s expires in %d days: get the new one from its owner" % (h.name, name, days))

def repository(h, name, uris, suites, key, components = ["main"], types = ["deb"], architectures = [], user = "", password = None):
    """Makes sure that apt knows a repository, and trusts it with one key.

    It writes /etc/apt/sources.list.d/NAME.sources, and the key to
    /etc/apt/keyrings/NAME.asc, which counts for this repository only. When
    anything changes, apt asks the repository for its lists. If that fails, the
    next run tries it again. From 30 days before the key expires, each run warns.

    The signatures cannot be turned off. Whoever holds the key can become root on
    the host, as with any repository of packages: compare its fingerprint with the
    one that its owner publishes before you put the key in the project.

    Args:
      h (host): the host.
      name (string): the name of the files: letters, digits, _ and -.
      uris (list[string]): where it is; several are mirrors with the same content.
      suites (list[string]): the releases, such as "trixie"; or one directory that
        ends with /, for a repository without releases.
      key (path): the public key, a file of the project, as text.
      components (list[string]): the parts of it; empty for a directory.
      types (list[string]): "deb", and "deb-src" for the sources.
      architectures (list[string]): such as "amd64"; empty for those of the host.
      user (string): the name for a repository that asks for one. Its addresses
        must be https.
      password (optional[secret]): its password, which goes into a file that only
        root can read.

    Returns:
      bool: whether something changed.

    Fails:
      When a value cannot be in such a file, the key is not a public key as text,
      or only one of user and password is given. With exit_code when the repository
      does not answer, or another key signed it. With precondition when another file
      of the host has the same repository with another key: apt would do nothing at
      all with both, so NAME.sources is removed again.

    Example:
      repository(h, name = "postgresql", uris = ["https://apt.postgresql.org/pub/repos/apt"], suites = ["trixie-pgdg"], key = "keys/postgresql.asc")
      repository(h, name = "shop", uris = ["https://apt.example.com/shop"], suites = ["./"], components = [], key = "keys/shop.asc", user = "web", password = secret("env:APT_PASSWORD"))
    """
    p = _paths(name)
    _check("uri", *uris)
    _check("suite", *suites)
    _check("component", *components)
    _check("type", *types)
    _check("architecture", *architectures)
    if not uris or not suites or not types:
        fail("%s: uris, suites and types need at least one value each" % name)
    for s in suites:
        if s.endswith("/") == bool(components):
            fail("%s: the suite %r %s" % (name, s, "is a directory: it takes no components" if components else "needs components, such as main"))
    if bool(user) != (password != None):
        fail("%s: user and password go together" % name)
    if user:
        _check("user", user)
        if type(password) != "secret":
            fail("%s: password must be a secret, such as secret(\"env:APT_PASSWORD\")" % name)
        for u in uris:
            if not u.startswith("https://"):
                fail("%s: %s would send the password in the clear: use https" % (name, u))
    _public_key(key)

    changed = [
        # Debian before 12 does not have it
        file.directory(h, path = "/etc/apt/keyrings", mode = "0755", _become = True).changed,
        file.copy(h, src = key, dest = p.key, mode = "0644", owner = "root", group = "root", _become = True).changed,
    ]
    if user:
        text = template.render(src = "debian/templates/auth.conf", machines = [u[len("https://"):].rstrip("/") for u in uris], user = user, password = password)
        changed.append(file.content(h, path = p.auth, secret_data = text, mode = "0600", owner = "root", group = "root", _become = True).changed)
    else:
        changed.append(file.absent(h, path = p.auth, _become = True).changed)
    text = template.render(src = "debian/templates/repository.sources", types = types, uris = uris, suites = suites, components = components, architectures = architectures, key = p.key)
    changed.append(file.content(h, path = p.sources, data = text, mode = "0644", owner = "root", group = "root", _become = True).changed)
    _warn_of_end(h, name, p.key)
    if any(changed):
        cmd.sh(h, src = "debian/scripts/forget.sh", args = [name], _become = True)
    return cmd.ensure(h, src = "debian/scripts/refresh.sh", args = [name], _become = True, _timeout = "10m").changed or any(changed)

def no_repository(h, name):
    """Makes sure that apt does not know a repository of repository().

    Its file, its key and its password go. Packages that came from it stay, and get
    no updates any more.

    Args:
      h (host): the host.
      name (string): the name that repository() got.

    Returns:
      bool: whether something changed.

    Fails:
      When the name cannot be one.

    Example:
      no_repository(h, "postgresql")
    """
    p = _paths(name)
    # the file that names the key goes first: apt fails on one whose key is gone
    return any([file.absent(h, path = f, _become = True).changed for f in [p.sources, p.key, p.auth]])

def _mark(h, state, names):
    """Holds packages or lets them go, for hold() and unhold()."""
    _check("package", *names)
    return bool(names) and cmd.ensure(h, src = "debian/scripts/hold.sh", args = [state] + names, _become = True).changed

def hold(h, names):
    """Makes sure that apt leaves packages as they are.

    Neither an upgrade nor pkg.package changes or removes them until unhold(). A
    package that is not installed yet stays so.

    Args:
      h (host): the host.
      names (list[string]): the packages. Others that are held stay so.

    Returns:
      bool: whether something changed.

    Fails:
      With exit_code when apt does not know a package.

    Example:
      hold(h, ["postgresql-17"])
    """
    return _mark(h, "hold", names)

def unhold(h, names):
    """Makes sure that apt may change packages again.

    Args:
      h (host): the host.
      names (list[string]): the packages.

    Returns:
      bool: whether something changed.

    Example:
      unhold(h, ["postgresql-17"])
      pkg.package(h, name = "postgresql-17", state = "latest", _become = True)
      hold(h, ["postgresql-17"])
    """
    return _mark(h, "unhold", names)

def answers(h, package, values):
    """Answers the questions of a package before it is installed.

    Packages ask them with debconf when they are installed, and take the answers
    from there. Once the package is installed this does nothing: some erase a
    password when they have used it, and most have their own files by then. To change
    a setting later, change those files.

    debconf-show PACKAGE, on a host that has the package, lists its questions.

    Args:
      h (host): the host.
      package (string): the package.
      values (map[string, any]): the answers, by question: a string, True or False,
        or a secret. Everybody on the host can read those that are not secrets.

    Returns:
      bool: whether something changed.

    Fails:
      When a question or the type of an answer cannot be one. With invalid_argument
      when an answer has more than one line.

    Example:
      answers(h, "postfix", {"postfix/main_mailer_type": "Internet Site", "postfix/mailname": h.name})
      pkg.package(h, name = "postfix", _become = True)
    """
    _check("package", package)
    _check("question", *values)
    if not values:
        return False
    lines = []
    for question, v in values.items():
        # debconf keeps passwords in a file that only root can read. It learns the
        # right type of the others from the package.
        kind = {"secret": "password", "bool": "boolean", "string": "string"}.get(type(v))
        if not kind:
            fail("%s: the answer to %s has the type %s: it must be a string, a bool or a secret" % (package, question, type(v)))
        value = ("true" if v else "false") if kind == "boolean" else v
        lines.append(template.render("{{.package}} {{.question}} {{.kind}} {{.value}}", package = package, question = question, kind = kind, value = value))
    text = template.render("{{join \"\\n\" .lines}}", lines = lines)
    given = {"secret_env": {"ANSWERS": text}} if type(text) == "secret" else {"env": {"ANSWERS": text}}
    return cmd.ensure(h, src = "debian/scripts/answers.sh", args = [package, str(len(lines))], _become = True, **given).changed

def deb(h, src, package, version):
    """Makes sure that a package from a file of the project is installed.

    apt installs what it depends on from the repositories. The file is sent only
    when the host has another version, or none; it may be an older one. Nothing
    checks a signature: the file is as trusted as the project.

    Args:
      h (host): the host.
      src (path): the .deb, a file of the project.
      package (string): the name of the package in it.
      version (string): its version, the whole of it: dpkg-deb -f FILE Version.

    Returns:
      bool: whether something changed.

    Fails:
      With precondition when the file has another package or version. With exit_code
      when apt cannot install it, such as for a package that is held.

    Example:
      deb(h, src = "dist/shop_1.4.2_amd64.deb", package = "shop", version = "1.4.2")
    """
    _check("package", package)
    _check("version", version)
    has = cmd.query(h, script = """dpkg-query -W -f '${db:Status-Status} ${Version}' "$1" 2>/dev/null""", args = [package], ok_codes = [0, 1]).out.stdout
    if has.strip() == "installed " + version:
        return False
    at = file.tempdir(h, _become = True).out.path + "/package.deb"
    file.copy(h, src = src, dest = at, _become = True)
    cmd.ensure(h, src = "debian/scripts/deb.sh", args = [at, package, version], _become = True, _timeout = "10m")
    # a simulation does not get as far as asking
    return True

def autoremove(h):
    """Removes the packages that nothing needs any more.

    Those are the ones that came with another package which is gone, old kernels
    among them. A package that somebody asked for by name stays, and so do
    configuration files. Look at a simulation first: apt cannot know what a program
    outside its packages uses.

    Args:
      h (host): the host.

    Returns:
      list[string]: the packages that it removed, or would remove in a simulation.

    Fails:
      With exit_code when apt cannot work out what depends on what.

    Example:
      gone = autoremove(h)
    """
    names = cmd.query(h, src = "debian/scripts/unneeded.sh", _become = True).out.stdout.split()
    if names:
        log.info("%s: nothing needs these packages: %s" % (h.name, ", ".join(names)))
        cmd.sh(h, src = "debian/scripts/autoremove.sh", _become = True, _timeout = "10m")
    return names
