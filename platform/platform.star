"""What differs between the systems that the library's modules run on.

That is the family of the system, the processor, and the init system with the
files of its services. A module asks platforms() once, then writes its services
with daemon() and starts them with running(), and never tests the name of a
system itself.

  ps = platforms(hosts, ["debian", "redhat", "alpine"], "openbao")
  changed = daemon(h, ps[h.name], "openbao", description = "OpenBao", command = "/usr/local/bin/bao", args = ["server"], user = "openbao")
  running(h, ps[h.name], "openbao", restart = changed)
"""

load("@op//cmd", "cmd")
load("@op//facts", "facts")
load("@op//file", "file")
load("@op//local", "local")
load("@op//service", "service")

REQUIRES = requires(sidera = "[0.13.0,)")

# used on a BSD only, by bash_scripts(); systemctl by removed()
TOOLS = tools(optional = ["grep", "head", "mktemp", "systemctl"])

# The processors, from the name that uname -m gives to the one that releases use.
ARCHS = {"x86_64": "amd64", "amd64": "amd64", "aarch64": "arm64", "arm64": "arm64"}

# The families of systems, and what each has of its own: the init system, which on
# a BSD is its own rc.d, the shell of an account that nobody logs in to, and the
# group of root's files.
FAMILIES = {
    "debian": struct(init = "systemd", nologin = "/usr/sbin/nologin", root_group = "root"),
    "redhat": struct(init = "systemd", nologin = "/sbin/nologin", root_group = "root"),
    "alpine": struct(init = "openrc", nologin = "/sbin/nologin", root_group = "root"),
    # the init system of each is its own rc.d
    "freebsd": struct(init = "freebsd", nologin = "/usr/sbin/nologin", root_group = "wheel"),
    "openbsd": struct(init = "openbsd", nologin = "/sbin/nologin", root_group = "wheel"),
    "netbsd": struct(init = "netbsd", nologin = "/sbin/nologin", root_group = "wheel"),
}

# Where each init system keeps the definition of a service, and the mode of the
# file: a script is executable.
DEFINITIONS = {
    "systemd": ("/etc/systemd/system/%s.service", "0644"),
    "openrc": ("/etc/init.d/%s", "0755"),
    "freebsd": ("/usr/local/etc/rc.d/%s", "0755"),
    "openbsd": ("/etc/rc.d/%s", "0755"),
    "netbsd": ("/etc/rc.d/%s", "0755"),
}

# The characters that an argument of a service may hold: systemd and the shell of
# OpenRC each expand some of the others.
SAFE = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_./:=,@+"

def platforms(hosts, supported, module):
    """Finds out what each host runs, and refuses what a module does not support.

    It asks all the hosts at once and changes nothing, so a course calls it first.

    Args:
      hosts (list[host]): the hosts.
      supported (list[string]): the families that the module supports, among
        "debian", "redhat", "alpine", "freebsd", "openbsd" and "netbsd".
      module (string): the name of the module, for the error.

    Returns:
      map[string, struct]: by the name of the host: family; os_id and version, as
        the system says them; kernel (linux, freebsd, openbsd or netbsd); arch (amd64
        or arm64); init (systemd, openrc, or the name of the BSD); nologin, the shell
        of an account that nobody logs in to; and root_group (root or wheel).

    Fails:
      When the family or the processor of a host is not supported. The error names
      every such host.

    Example:
      ps = platforms(hosts, ["debian", "redhat"], "patroni")
      log.info(ps[hosts[0].name].arch)
    """
    out, wrong = {}, []
    # The facts of the system only: they are quick, and need no root.
    for h, os in join([spawn(lambda h: (h, facts.gather(h, subsets = ["os"]).out.os), h) for h in hosts]):
        if os.family not in supported or os.family not in FAMILIES:
            wrong.append("%s runs %s" % (h.name, os.name or os.id))
        elif os.arch not in ARCHS:
            wrong.append("%s has the processor %s" % (h.name, os.arch))
        else:
            f = FAMILIES[os.family]
            out[h.name] = struct(
                family = os.family, os_id = os.id, version = os.version, kernel = os.kernel.lower(),
                arch = ARCHS[os.arch], init = f.init, nologin = f.nologin, root_group = f.root_group,
            )
    if wrong:
        fail("%s: %s: supported are the families %s, on amd64 and arm64" % (module, "; ".join(wrong), ", ".join(supported)))
    return out

def places(h, p, paths):
    """Makes the directories that every Linux has and no BSD.

    It does nothing on Linux.

    Args:
      h (host): the host.
      p (struct): its platform, from platforms().
      paths (list[path]): the directories, such as "/opt" and "/var/lib".

    Example:
      places(h, p, ["/opt", "/var/lib"])
    """
    for path in paths if p.kernel != "linux" else []:
        file.directory(h, path = path, owner = "root", group = p.root_group, mode = "0755", _become = True)

def bash_scripts(h, p, dir):
    """Has scripts that ask for /bin/bash run with the bash of a BSD's package.

    A BSD has bash elsewhere. The first line of each script changes, and its mode
    and its owner stay. It does nothing on Linux. The module installs bash itself.

    Args:
      h (host): the host.
      p (struct): its platform, from platforms().
      dir (path): the directory of the scripts, a copy of the module's own: never
        one that belongs to a package.

    Example:
      bash_scripts(h, p, "/opt/kafka/bin")
    """
    if p.kernel != "linux":
        cmd.ensure(h, src = "platform/scripts/bash.sh", args = [dir, "/usr/pkg/bin/bash" if p.kernel == "netbsd" else "/usr/local/bin/bash"], _become = True)

def daemon(h, p, name, description, command, user, args = [], env_file = "", env = {}, run_dir = "", notify = False, nofile = 0, after = [], confined = False, process = ""):
    """Writes the definition of a service, for the init system of the host.

    That is a systemd unit, or a script of OpenRC or of rc.d. It neither starts nor
    restarts anything: running() does. systemd, OpenRC and FreeBSD start a program
    again that fails; OpenBSD and NetBSD do not.

    Args:
      h (host): the host.
      p (struct): its platform, from platforms().
      name (string): the service. On a BSD: letters, digits and _.
      description (string): what it is, for people.
      command (path): the program, by its whole path.
      user (string): the user, and the group of the same name, that it runs as;
        "root" for a program that changes to its own user.
      args (list[string]): its arguments, which may hold spaces.
      env_file (path): a file of NAME=VALUE lines, read as they are, without quotes.
        On OpenBSD, user must be able to read it.
      env (map[string, string]): further variables.
      run_dir (string): a directory of /run (/var/run on a BSD), by its name, to make
        for user before each start.
      notify (bool): whether the program tells systemd when it is ready.
      nofile (int): how many files it may have open; 0 keeps the limit of the
        system. FreeBSD gives as many as it can already.
      after (list[string]): services of the same host to start first. OpenBSD starts
        them in the order they were enabled.
      confined (bool): whether the distributions have a SELinux domain or an AppArmor
        profile for the program, as for slapd. The isolation of systemd is then left
        off: NoNewPrivileges keeps a program out of its SELinux domain, and a private
        view of the file system hides the log from AppArmor.
      process (string): for a command that is a script. OpenBSD finds a service by
        its command line: a regular expression (extended) that matches the whole
        line, also that of a program which takes the place of the script.

    Returns:
      bool: whether the definition changed, so that the service needs a restart.

    Fails:
      Before anything changes: when an argument holds a character that the init
      system would expand, or a BSD does not take the name.

    Example:
      changed = daemon(h, p, "etcd", description = "etcd", command = "/usr/local/bin/etcd", args = ["--name=" + h.name], user = "etcd", notify = True)
    """
    # A character that is expanded would run something else than what the course says.
    for a in [command, run_dir] + args + env.values():
        for c in a.elems():
            if c not in SAFE and not (c == " " and a in args):
                fail("service %s: %r holds %r, which the init system may expand" % (name, a, c))
    if p.kernel != "linux" and not name.replace("_", "").isalnum():
        fail("service %s: the rc.d of a BSD takes letters, digits and _ in a name" % name)
    path, mode = DEFINITIONS[p.init]
    # OpenRC and FreeBSD read command_args twice: the quotes are for the second time
    quote = '\\"%s\\"' if p.init in ["openrc", "freebsd"] else '"%s"'
    text = template.render(
        local.read(src = "platform/templates/service." + p.init).out.content,
        name = name, description = description, command = command, args = " ".join([quote % a if " " in a else a for a in args]), run_dir = run_dir, user = user, group = p.root_group if user == "root" else user,
        env_file = env_file, env = ["%s=%s" % (k, env[k]) for k in sorted(env)], notify = notify, nofile = nofile, after = after, confined = confined, process = process,
    )
    changed = False
    if p.init == "freebsd":
        # A FreeBSD without any package has no such directory.
        file.directory(h, path = "/usr/local/etc/rc.d", _become = True)
    if p.init == "openbsd" and nofile:
        # the login class of the service's name: the system's gives 128 files
        file.directory(h, path = "/etc/login.conf.d", _become = True)
        changed = file.content(h, path = "/etc/login.conf.d/" + name, mode = "0644", _become = True,
                               data = "%s:\\\n\t:openfiles=%d:\\\n\t:coredumpsize=0:\\\n\t:tc=daemon:\n" % (name, nofile)).changed
    # The definition itself. The file is replaced in one step, never half written.
    return file.content(h, path = path % name, data = text, mode = mode, _become = True).changed or changed

def running(h, p, name, restart = False):
    """Starts a service, now and at each boot.

    Args:
      h (host): the host.
      p (struct): its platform, from platforms().
      name (string): the service, which daemon() or a package defined.
      restart (bool): restart it if it ran already: give what daemon() returned.

    Returns:
      bool: whether it had to start it. False also when it only restarted it.

    Example:
      started = running(h, p, "etcd", restart = changed)
    """
    # At boot. systemd also reads the definitions again, as one may be new.
    service.service(h, name = name, enabled = True, daemon_reload = p.init == "systemd", _become = True)
    started = service.service(h, name = name, state = "started", _become = True).changed
    # One that has just started has the new definition already.
    if restart and not started:
        service.restart(h, name = name, _become = True)
    return started

def removed(h, p, name):
    """Stops a service that daemon() or a module defined, and removes its definition.

    It touches neither the program nor its data. A host without the definition stays
    as it is.

    Args:
      h (host): the host.
      p (struct): its platform, from platforms().
      name (string): the service.

    Returns:
      bool: whether the definition was there.

    Example:
      removed(h, p, "etcd")
    """
    path = DEFINITIONS[p.init][0] % name
    if not file.stat(h, path = path, _become = True).out.exists:
        return False
    service.service(h, name = name, state = "stopped", enabled = False, _become = True)
    file.absent(h, path = path, _become = True)
    if p.init == "systemd":
        # It remembers the unit until it is told to look again.
        cmd.sh(h, script = "systemctl daemon-reload", _become = True)
    if p.init == "openbsd":
        file.absent(h, path = "/etc/login.conf.d/" + name, _become = True)
    return True

def numbers(version):
    """Splits a version into its numbers, which compare as versions do.

    Args:
      version (string): numbers with dots between them, such as "3.6.18".

    Returns:
      list[int]: the numbers: [3, 6, 18], which is more than [3, 6, 5].

    Fails:
      When version has anything else in it.

    Example:
      numbers("3.6.18") > numbers("3.6.5")   # True
    """
    parts = version.split(".")
    if [n for n in parts if not n.isdigit()]:
        fail("%r is not a version: want numbers with dots between them" % version)
    return [int(n) for n in parts]
