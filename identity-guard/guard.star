"""Closes the metadata service of a cloud machine to all but a few programs.

It installs identity-guard and brings what that needs: bpf among the security modules
of the kernel, and a file system on which programs can be sealed. Then it copies the
programs, seals them, and writes the configuration with their checksums.

  s = settings(yaml.decode(text), package = "dist/identity-guard_0.1.0_linux_{arch}.{format}")
  ps = platforms(hosts, FAMILIES, "identity-guard")
  install(h, ps[h.name], s)
"""

load("@op//cmd", "cmd")
load("@op//file", "file")
load("@op//pkg", "pkg")
load("@op//service", "service")
load("@op//system", "system")

REQUIRES = requires(sidera = "[0.18.0,)")

TOOLS = tools(
    required = ["findmnt", "grep", "systemctl"],
    # of one family of systems, or only where the host needs the change
    optional = ["apt-get", "dpkg-deb", "dpkg-query", "grubby", "mount", "mountpoint", "restorecon", "rpm", "truncate", "umount", "update-grub"],
    provides = provides(packages = ["e2fsprogs"], tools = ["identity-guard", "lsattr", "mkfs.ext4", "tune2fs"]),
)

# The families of systems that the module supports.
FAMILIES = ["debian", "redhat"]
# Where the programs go that the module copies.
PROGRAMS = "/opt/metadata-clients"
# The file with their file system, on a host whose own cannot seal programs.
IMAGE = "/var/lib/metadata-clients.img"
# The configuration of identity-guard.
CONFIG = "/etc/identity-guard/config.yaml"
# Where a host keeps the package, to see whether it has another one.
CACHE = "/var/cache/identity-guard"

def settings(config, package, checksums = "", restart = False):
    """Checks the configuration and collects what install() needs.

    Args:
      config (dict): the configuration of identity-guard, as its manual has it, but for
        two things. mode is "observe" if it is not given: nothing is refused then, and
        the log has what would be. And a process has src, a program of the project that
        the module copies to PROGRAMS, or path, one that is on the host already; its
        sum is not needed. In src {arch} stands for amd64 or arm64.
      package (string): the package of identity-guard: a file of the project, or an
        address that begins with https://. {arch} stands for amd64 or arm64, and
        {format} for deb or rpm.
      checksums (string): the text of checksums.txt, which each release has. An address
        needs it, so that nobody can put another package there.
      restart (bool): whether a host may restart, if bpf is not active in its kernel
        yet, as on Ubuntu 24.04.

    Returns:
      struct: config, sources (the src of each process that has one), package,
        checksums and restart.

    Fails:
      When a process has not one of src and path, when its name cannot be that of a
      file, and for an address without checksums. identity-guard itself checks the
      rest, on the host, before anything is in force.

    Example:
      s = settings(yaml.decode(text), package = "dist/identity-guard_0.1.0_linux_{arch}.{format}")
    """
    if type(config) != "dict" or type(config.get("processes", {})) != "dict":
        fail("identity-guard: the configuration: want the lists of its manual")
    if package.startswith("http:"):
        fail("identity-guard: package: want https://, or a file of the project")
    if package.startswith("https:") and not checksums:
        fail("identity-guard: package is an address: give the checksums of the release")
    sources, processes = {}, {}
    for name, p in config.get("processes", {}).items():
        if type(p) != "dict" or bool(p.get("src")) == bool(p.get("path")):
            fail("identity-guard: process %r: want src, a program of the project, or path, one of the host" % name)
        if p.get("src"):
            if not re.match(r"[A-Za-z0-9][A-Za-z0-9._-]*$", name):
                fail("identity-guard: process %r: its name is also that of its file: want letters, digits, dots, - and _" % name)
            if p.get("sha256"):
                fail("identity-guard: process %r: the module computes the sum of src: take out sha256" % name)
            sources[name] = p["src"]
        processes[name] = dict([(k, v) for k, v in p.items() if k != "src"] + ([("path", "%s/%s" % (PROGRAMS, name))] if p.get("src") else []))
    whole = {"mode": "observe"}
    whole.update(config)
    whole["processes"] = processes
    return struct(config = whole, sources = sources, package = package, checksums = checksums, restart = restart)

def _sum(checksums, name):
    """The SHA-256 of a file in the text of checksums.txt."""
    found = [l.split()[0] for l in checksums.split("\n") if len(l.split()) == 2 and l.split()[1].removeprefix("*") == name]
    if len(found) != 1:
        fail("identity-guard: the checksums have no %s" % name)
    return found[0]

def software(h, p, s):
    """Installs the package, if the host has another version or none.

    The policies that are in force stay in force meanwhile.

    Args:
      h (host): the host.
      p (struct): its platform, from platforms() of //platform/platform.star.
      s (struct): what settings() returns.

    Returns:
      bool: whether something changed.

    Fails:
      When the package does not have its checksum, or cannot be installed.

    Example:
      software(h, ps[h.name], s)
    """
    kind = "deb" if p.family == "debian" else "rpm"
    source = s.package.replace("{arch}", p.arch).replace("{format}", kind)
    at = "%s/identity-guard.%s" % (CACHE, kind)
    sha256 = _sum(s.checksums, source.split("/")[-1]) if s.checksums else ""
    file.directory(h, path = CACHE, owner = "root", group = "root", mode = "0755", _become = True)
    if source.startswith("https:"):
        file.download(h, url = source, sha256 = sha256, dest = at, mode = "0644", _become = True)
    else:
        sent = file.copy(h, src = source, dest = at, mode = "0644", _become = True)
        if sha256 and is_known(sent.out) and sent.out.sha256 != sha256:
            fail("identity-guard: %s does not have the sum in the checksums" % source)
    return cmd.ensure(h, src = "identity-guard/scripts/package.sh", args = [at], _become = True, _timeout = "10m").changed

def _kernel(h, restart):
    """Has bpf among the active security modules, with a restart if that is allowed."""
    def active():
        return cmd.query(h, script = "cat /sys/kernel/security/lsm", _become = True).out.stdout.strip().split(",")

    if "bpf" in active():
        return
    if not restart:
        fail("identity-guard: %s needs a parameter of the kernel, and a restart: allow it with restart" % h.name)
    cmd.ensure(h, src = "identity-guard/scripts/parameter.sh", _become = True, _timeout = "5m")
    log.info("%s restarts, to have bpf among its security modules" % h.name)
    if system.reboot(h, _become = True).changed and "bpf" not in active():
        fail("identity-guard: %s started without bpf among its security modules: is another boot loader in use?" % h.name)

def install(h, p, s):
    """Puts the configuration into force on a host, or brings it up to date.

    A second call changes nothing. If identity-guard runs already, its policies stay in
    force until the new ones are. A program that is replaced is refused from then on
    until the end of the call, some seconds later.

    Args:
      h (host): the host.
      p (struct): its platform, from platforms() of //platform/platform.star.
      s (struct): what settings() returns.

    Returns:
      bool: whether something changed.

    Fails:
      When the host would have to restart and may not, before anything changes. When
      the package does not have its checksum. When identity-guard refuses a program or
      the configuration: the old configuration then stays in force.

    Example:
      install(h, ps[h.name], s)
    """
    _kernel(h, s.restart)
    changed = software(h, p, s)
    if s.sources:
        # images of Enterprise Linux may come without it
        pkg.package(h, name = "e2fsprogs", _become = True)
        cmd.ensure(h, src = "identity-guard/scripts/disk.sh", args = [PROGRAMS, IMAGE], _become = True)
        file.directory(h, path = PROGRAMS, owner = "root", group = "root", mode = "0755", _become = True)
    processes = {}
    for name, process in s.config["processes"].items():
        if name in s.sources:
            changed = file.copy(h, src = s.sources[name].replace("{arch}", p.arch), dest = process["path"], owner = "root", group = "root", mode = "0755", _become = True).changed or changed
        # a program that was replaced is a new file, without a seal
        changed = cmd.ensure(h, src = "identity-guard/scripts/seal.sh", args = [process["path"]], _become = True).changed or changed
        found = file.stat(h, path = process["path"], checksum = True, _become = True).out
        if not is_known(found) or not is_known(found.sha256) or not found.sha256:
            # only in a simulation: the program is not there yet
            log.info("%s: the configuration comes with the programs" % h.name)
            return True
        processes[name] = dict(process.items() + [("sha256", process.get("sha256") or found.sha256)])
    config = dict(s.config.items() + [("processes", processes)])
    # JSON is YAML too, and no text of the caller can end a string in it
    written = file.content(
        h,
        path = CONFIG,
        data = json.indent(json.encode(config)) + "\n",
        owner = "root",
        group = "root",
        mode = "0600",
        validate = ["/usr/bin/identity-guard", "config", "check", "--config", "{}"],
        _become = True,
    )
    started = service.service(h, name = "identity-guard", state = "started", enabled = True, _become = True)
    # a run that was cut off may have written the configuration, and not restarted
    stale = "configuration has changed since" in status(h).policies
    if (changed or written.changed or stale) and not started.changed:
        service.restart(h, name = "identity-guard", _become = True)
    return changed or written.changed or stale or started.changed

def status(h):
    """Tells what is in force on a host.

    Args:
      h (host): the host.

    Returns:
      struct: version, empty without identity-guard; running, whether the service
        reports refusals; and policies, what the kernel has, as text. The policies are
        in force without the service too.

    Example:
      log.info(status(h).policies)
    """
    lines = cmd.query(h, src = "identity-guard/scripts/status.sh", _become = True).out.stdout.strip().split("\n")
    if len(lines) < 2:
        return struct(version = "", running = False, policies = "")
    return struct(version = lines[0], running = lines[1] == "active", policies = "\n".join(lines[2:]))

def uninstall(h, data = False):
    """Removes identity-guard: what it protected is open to everyone then.

    The parameter of the kernel stays, as it changes nothing by itself.

    Args:
      h (host): the host.
      data (bool): delete the configuration too, and PROGRAMS with all that is in it.

    Returns:
      bool: whether something changed.

    Example:
      uninstall(h)
    """
    changed = pkg.package(h, name = "identity-guard", state = "absent", _become = True).changed
    if data:
        changed = cmd.ensure(h, src = "identity-guard/scripts/remove.sh", args = [PROGRAMS, IMAGE], _become = True).changed or changed
    return changed
