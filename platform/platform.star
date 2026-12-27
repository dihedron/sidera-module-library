"""What differs between the systems the library's modules run on: the family,
the processor, the init system. Modules ask it, and never test the system's
name themselves.

    ps = platforms(hosts, ["debian", "redhat", "alpine"], "openbao")
    changed = daemon(h, ps[h.name], "openbao", description = "OpenBao", command = "/usr/local/bin/bao", args = [...], user = "openbao")
    running(h, ps[h.name], "openbao", restart = changed)
"""

load("@op//cmd", "cmd")
load("@op//facts", "facts")
load("@op//file", "file")
load("@op//local", "local")
load("@op//service", "service")

REQUIRES = requires(sidera = "[0.13.0,)")

# used on a BSD only, by bash_scripts()
TOOLS = tools(optional = ["grep", "head", "mktemp"])

# uname -m, to the names that releases use
ARCHS = {"x86_64": "amd64", "amd64": "amd64", "aarch64": "arm64", "arm64": "arm64"}

FAMILIES = {
    "debian": struct(init = "systemd", nologin = "/usr/sbin/nologin", root_group = "root"),
    "redhat": struct(init = "systemd", nologin = "/sbin/nologin", root_group = "root"),
    "alpine": struct(init = "openrc", nologin = "/sbin/nologin", root_group = "root"),
    # the init system of each is its own rc.d
    "freebsd": struct(init = "freebsd", nologin = "/usr/sbin/nologin", root_group = "wheel"),
    "openbsd": struct(init = "openbsd", nologin = "/sbin/nologin", root_group = "wheel"),
    "netbsd": struct(init = "netbsd", nologin = "/sbin/nologin", root_group = "wheel"),
}

# where each init system keeps the definition of a service, and its mode
DEFINITIONS = {
    "systemd": ("/etc/systemd/system/%s.service", "0644"),
    "openrc": ("/etc/init.d/%s", "0755"),
    "freebsd": ("/usr/local/etc/rc.d/%s", "0755"),
    "openbsd": ("/etc/rc.d/%s", "0755"),
    "netbsd": ("/etc/rc.d/%s", "0755"),
}

# what an argument of a service may hold: systemd and OpenRC's shell each
# expand some of the other characters
SAFE = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_./:=,@+"

def platforms(hosts, supported, module):
    """The platform of each host, by its name: family, os_id, version, kernel
    (linux, freebsd, openbsd or netbsd), arch (amd64 or arm64), init (systemd,
    openrc, or the name of the BSD), nologin and root_group (root or wheel).

    Fails, naming every host the module does not support, before anything
    changes on any."""
    out, wrong = {}, []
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
    """Makes the directories paths, such as /opt and /var/lib, which every
    Linux has and no BSD."""
    for path in paths if p.kernel != "linux" else []:
        file.directory(h, path = path, owner = "root", group = p.root_group, mode = "0755", _become = True)

def bash_scripts(h, p, dir):
    """Has the scripts of dir that ask for /bin/bash run with the bash of a
    BSD's package, which is elsewhere. dir is a copy of the module's own."""
    if p.kernel != "linux":
        cmd.ensure(h, src = "platform/scripts/bash.sh", args = [dir, "/usr/pkg/bin/bash" if p.kernel == "netbsd" else "/usr/local/bin/bash"], _become = True)

def daemon(h, p, name, description, command, user, args = [], env_file = "", env = {}, run_dir = "", notify = False, nofile = 0, after = [], confined = False, process = ""):
    """Writes the definition of the service name for the init system of h: a
    systemd unit, or an OpenRC or rc.d script. Returns whether it changed.

    On OpenBSD and NetBSD, nothing starts a program again that ends by itself.

    command, args: the program, by its whole path, and its arguments, which
      may hold spaces.
    user: the user, and the group of the same name, it runs as; root for a
      program that changes to its own user.
    run_dir: a directory of /run (/var/run on a BSD) to make for user before
      each start, by name.
    env_file: a file of NAME=VALUE lines, read as they are, without quotes. On
      OpenBSD, user must be able to read it.
    env: further variables.
    notify: the program tells systemd when it is ready.
    nofile: the limit of open files; 0 keeps the system's. FreeBSD already
      gives as many as the system allows.
    after: services of the same host to start first. OpenBSD starts them in
      the order they were enabled.
    confined: the distributions' SELinux and AppArmor policies have a domain
      or a profile for the program (slapd). systemd's own isolation is then
      left off: NoNewPrivileges keeps a program out of its SELinux domain,
      and a private view of the file system hides the log from AppArmor.
    process: OpenBSD finds a service by its command line, which is not command
      and args where these are a script: an extended regular expression that
      matches the whole line, of a program that takes the script's place too.
    """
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
        file.directory(h, path = "/usr/local/etc/rc.d", _become = True)
    if p.init == "openbsd" and nofile:
        # the login class of the service's name: the system's gives 128 files
        file.directory(h, path = "/etc/login.conf.d", _become = True)
        changed = file.content(h, path = "/etc/login.conf.d/" + name, mode = "0644", _become = True,
                               data = "%s:\\\n\t:openfiles=%d:\\\n\t:coredumpsize=0:\\\n\t:tc=daemon:\n" % (name, nofile)).changed
    return file.content(h, path = path % name, data = text, mode = mode, _become = True).changed or changed

def running(h, p, name, restart = False):
    """Starts the service name, now and at boot; restart restarts it, if it ran
    already. Returns whether it started it."""
    service.service(h, name = name, enabled = True, daemon_reload = p.init == "systemd", _become = True)
    started = service.service(h, name = name, state = "started", _become = True).changed
    if restart and not started:
        service.restart(h, name = name, _become = True)
    return started
