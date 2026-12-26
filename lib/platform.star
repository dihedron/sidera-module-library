"""What differs between the systems the library's modules run on: the family,
the processor, the init system. Modules ask it, and never test the system's
name themselves.

    ps = platforms(hosts, ["debian", "redhat", "alpine"], "openbao")
    changed = daemon(h, ps[h.name], "openbao", description = "OpenBao", command = "/usr/local/bin/bao", args = [...], user = "openbao")
    running(h, ps[h.name], "openbao", restart = changed)
"""

load("@op//facts", "facts")
load("@op//file", "file")
load("@op//local", "local")
load("@op//service", "service")

# uname -m, to the names that releases use
ARCHS = {"x86_64": "amd64", "amd64": "amd64", "aarch64": "arm64", "arm64": "arm64"}

FAMILIES = {
    "debian": struct(init = "systemd", nologin = "/usr/sbin/nologin"),
    "redhat": struct(init = "systemd", nologin = "/sbin/nologin"),
    "alpine": struct(init = "openrc", nologin = "/sbin/nologin"),
}

# what an argument of a service may hold: systemd and OpenRC's shell each
# expand some of the other characters
SAFE = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_./:=,@+"

def platforms(hosts, supported, module):
    """The platform of each host, by its name: family, os_id, version, kernel
    (linux), arch (amd64 or arm64), init (systemd or openrc) and nologin.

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
                arch = ARCHS[os.arch], init = f.init, nologin = f.nologin,
            )
    if wrong:
        fail("%s: %s: supported are the families %s, on amd64 and arm64" % (module, "; ".join(wrong), ", ".join(supported)))
    return out

def daemon(h, p, name, description, command, user, args = [], env_file = "", env = {}, notify = False, nofile = 0, after = []):
    """Writes the definition of the service name for the init system of h: a
    systemd unit, or an OpenRC script. Returns whether it changed.

    command, args: the program, by its whole path, and its arguments.
    user: the user, and the group of the same name, it runs as.
    env_file: a file of NAME=VALUE lines, read as they are, without quotes.
    env: further variables.
    notify: the program tells systemd when it is ready.
    nofile: the limit of open files; 0 keeps the system's.
    after: services of the same host to start first.
    """
    for a in [command] + args + env.values():
        for c in a.elems():
            if c not in SAFE:
                fail("service %s: %r holds %r, which the init system may expand" % (name, a, c))
    systemd = p.init == "systemd"
    src = "lib/templates/service.systemd" if systemd else "lib/templates/service.openrc"
    text = template.render(
        local.read(src = src).out.content,
        name = name, description = description, command = command, args = " ".join(args), user = user,
        env_file = env_file, env = ["%s=%s" % (k, env[k]) for k in sorted(env)], notify = notify, nofile = nofile, after = after,
    )
    path = "/etc/systemd/system/%s.service" % name if systemd else "/etc/init.d/" + name
    return file.content(h, path = path, data = text, mode = "0644" if systemd else "0755", _become = True).changed

def running(h, p, name, restart = False):
    """Starts the service name, now and at boot, and restarts it with restart."""
    service.service(h, name = name, state = "started", enabled = True, daemon_reload = p.init == "systemd", _become = True)
    if restart:
        service.restart(h, name = name, _become = True)
