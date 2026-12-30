"""Tests of updates/updates.star and its course against mocked operations.

sidera course test updates
"""

load("//updates/update.star", "main")
load("//updates/updates.star", "apply", "pending", "restart", "restart_reasons", "stale")

PLAN = """update curl 8.5.0-2 8.5.0-3
new libfoo2 2.0-1
held postgresql-17 17.1-1 17.2-1
security curl
security postgresql-17
"""

def world(plan = "", manager = "apt-get", reasons = "", old = "", left = ""):
    """A host: what its package manager would do, why it should restart, which services
    are stale, and which files an update leaves."""
    def query(c):
        src = c.args.get("src") or ""
        if src.endswith("reasons.sh"):
            return {"returns": {"stdout": reasons}}
        if src.endswith("stale.sh"):
            return {"returns": {"stdout": old}}
        return {"returns": {"stdout": plan if src else manager + "\n"}}

    mock.op("cmd.query", answer = query)
    mock.op("cmd.sh", returns = {"stdout": left})
    mock.op("system.reboot", changed = True)

def a():
    return host("a", address = "10.1.2.4")

def ran():
    """The scripts that changed something, with their arguments."""
    return [(c.args["src"], c.args["args"]) for c in mock.calls("cmd.sh")]

def test_pending(ctx):
    world(PLAN)
    got = [(p.name, p.old, p.new, p.security, p.held) for p in pending(a())]
    assert.eq(got, [("curl", "8.5.0-2", "8.5.0-3", True, False), ("postgresql-17", "17.1-1", "17.2-1", True, True)])
    pending(a(), security = True)
    asked = [c.args["args"] for c in mock.calls("cmd.query") if c.args.get("src")]
    assert.eq(asked, [["plan", "", "", ""], ["plan", "yes", "", ""]])
    assert.eq(ran(), [])

def test_apply(ctx):
    world(PLAN, left = "/etc/curl.conf.dpkg-dist\n")
    done = apply(a(), security = True, exclude = ["nginx", "libc6:i386"])
    assert.eq([u.name for u in done], ["curl"])
    assert.eq(ran(), [("updates/scripts/apt.sh", ["install", "yes", "nginx libc6:i386", ""])])

def test_managers(ctx):
    for manager, script in [("apt-get", "apt"), ("dnf", "dnf"), ("apk", "apk")]:
        world(PLAN, manager = manager)
        apply(a())
        assert.eq(ran()[-1][0], "updates/scripts/%s.sh" % script)
    assert.fails(lambda: apply(a(), security = True), "Alpine")
    world(manager = "")
    assert.fails(lambda: pending(a()), "apt, dnf or apk")

def test_nothing_to_do(ctx):
    for plan in ["", "held curl 1-1 2-1\nsecurity curl\n"]:
        world(plan)
        assert.eq(apply(a()), [])
    assert.eq(ran(), [])
    # an earlier run was cut off: only a new one puts that right
    world("repair\n")
    assert.eq(apply(a()), [])
    assert.eq(len(ran()), 1)

def test_removals(ctx):
    world("update shop 1-1 2-1\nremove old-shop\nremove older-shop\n")
    assert.fails(lambda: apply(a()), "would remove old-shop, older-shop")
    assert.fails(lambda: apply(a(), removals = ["old-shop"]), "would remove older-shop")
    assert.eq(ran(), [])
    assert.eq(len(apply(a(), removals = ["old-shop", "older-shop"])), 1)
    assert.eq(ran()[0][1], ["install", "", "", "old-shop older-shop"])

def test_names(ctx):
    world(PLAN)
    for name in ["", "-y", "a b", "a;b", "$(x)", "a*", "a\n"]:
        assert.fails(lambda: apply(a(), exclude = [name]), "not the name of a package")
        assert.fails(lambda: apply(a(), removals = [name]), "not the name of a package")
    assert.eq(ran(), [])

def test_restart(ctx):
    world(reasons = "the kernel 6.2 is installed, and 6.1 runs\n", old = "nginx\n")
    assert.eq(restart(a(), timeout = "5m"), "host")
    assert.eq([c.args["timeout"] for c in mock.calls("system.reboot")], ["5m0s"])
    assert.eq(ran(), [])

def test_restart_services(ctx):
    world(old = "dbus\ngetty@tty1\nnginx\nssh\nuser@0\n")
    assert.eq(restart_reasons(a()), [])
    assert.eq(stale(a()), ["dbus", "getty@tty1", "nginx", "ssh", "user@0"])
    assert.eq(restart(a(), services = False), "")
    assert.eq(ran(), [])
    assert.eq(restart(a()), "services")
    assert.eq(ran(), [("updates/scripts/restart.sh", ["nginx", "ssh"])])
    world(old = "user@0\n")
    assert.eq(restart(a()), "")
    assert.eq(mock.calls("system.reboot"), [])

def settings(**kw):
    """The settings of the course, with its defaults."""
    p = {"hosts": "all", "batch": 1, "security": False, "exclude": [], "restarts": True, "port": 443}
    p.update(kw)
    hosts = [host(n, address = "10.1.2.4") for n in ["a", "b"]]
    return struct(params = struct(**p), fleet = struct(select = lambda expr: hostset(hosts)))

def test_course(ctx):
    world(PLAN, old = "nginx\n")
    got = main(settings())
    assert.eq(got["b"], {"updates": ["curl 8.5.0-2 8.5.0-3"], "restarted": "services"})
    assert.eq(main(settings(restarts = False))["a"]["restarted"], "")
    # the first host that fails stops the rest
    world("remove old-shop\n")
    before = len(mock.calls("cmd.query"))
    assert.fails(lambda: main(settings()))
    assert.eq(len(mock.calls("cmd.query")) - before, 2)
