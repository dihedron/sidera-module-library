"""Tests of identity-guard/guard.star and its courses against mocked operations.

sidera course test identity-guard
"""

load("//identity-guard/guard.star", "install", "settings", "software", "status", "uninstall")

SUM = "a" * 64
DEB = "identity-guard_0.1.0_linux_amd64.deb"
CHECKSUMS = "%s  %s\n%s  other.deb\n" % (SUM, DEB, "b" * 64)
P = struct(family = "debian", arch = "amd64")

def config(**more):
    """A configuration with a program of the project and one of the host."""
    return dict({
        "destinations": {"metadata": [{"proto": "tcp", "address": "169.254.169.254", "ports": [80]}]},
        "users": {"spire": {"name": "spire"}},
        "processes": {"agent": {"src": "bin/agent-{arch}"}, "tool": {"path": "/opt/tool", "dynamic": True}},
        "policies": [{"process": "agent", "user": "spire", "destination": "metadata", "action": "allow"}],
    }, **more)

def world(lsm = "lockdown,bpf", changed = True, lines = ""):
    """A host: its security modules, whether it needs the changes, and its status."""
    mock.op("cmd.query", answer = lambda c: {"returns": {"stdout": lines if c.args.get("src") else lsm + "\n"}})
    mock.op("cmd.ensure", changed = changed)
    mock.op("file.copy", returns = {"sha256": SUM}, changed = changed)
    mock.op("file.download", changed = changed)
    mock.op("file.directory")
    mock.op("file.stat", returns = {"sha256": SUM})
    mock.op("file.content", changed = changed)
    mock.op("pkg.package", changed = changed)
    mock.op("service.service")
    mock.op("service.restart", changed = True)
    mock.op("system.reboot", changed = True)

def a():
    return host("a", address = "10.1.2.4")

def scripts():
    """The scripts that made sure of something, with their arguments."""
    return [(c.args["src"].split("/")[-1], c.args.get("args") or []) for c in mock.calls("cmd.ensure")]

def test_settings(ctx):
    s = settings(config(), "x.deb")
    assert.eq(s.config["mode"], "observe")
    assert.eq(s.sources, {"agent": "bin/agent-{arch}"})
    assert.eq(s.config["processes"], {"agent": {"path": "/opt/identity-guard/agent"}, "tool": {"path": "/opt/tool", "dynamic": True}})
    assert.eq(settings(config(mode = "enforce"), "x.deb").config["mode"], "enforce")

def test_a_sum_that_a_package_brings(ctx):
    world()
    install(a(), P, settings(config(processes = {"agent": {"path": "/usr/bin/agent", "sha256": "packaged"}}), DEB))
    data = json.decode(mock.calls("file.content")[0].args["data"])
    assert.eq(data["processes"], {"agent": {"path": "/usr/bin/agent", "sha256": "packaged"}})

def test_settings_refuses(ctx):
    for processes, words in [
        ({"a": {}}, "want src"),
        ({"a": {"src": "a", "path": "/a"}}, "want src"),
        ({"a": None}, "want src"),
        ({"../a": {"src": "a"}}, "that of its file"),
        ({"a/b": {"src": "a"}}, "that of its file"),
        ({"a\n": {"src": "a"}}, "that of its file"),
        ({"a": {"src": "a", "sha256": SUM}}, "take out sha256"),
        ([], "want the lists"),
    ]:
        assert.fails(lambda: settings(config(processes = processes), "x.deb"), words)
    assert.fails(lambda: settings(config(), "http://x/x.deb"), "want https")
    assert.fails(lambda: settings(config(), "https://x/x.deb"), "give the checksums")

def test_software(ctx):
    world()
    url = "https://example.org/identity-guard_0.1.0_linux_{arch}.{format}"
    software(a(), P, settings({}, url, checksums = CHECKSUMS))
    got = mock.calls("file.download")[0].args
    assert.eq((got["url"], got["sha256"]), ("https://example.org/" + DEB, SUM))
    assert.eq(scripts(), [("package.sh", ["/var/cache/identity-guard/identity-guard.deb"])])
    # the release has none for this processor
    arm = struct(family = "redhat", arch = "arm64")
    assert.fails(lambda: software(a(), arm, settings({}, url, checksums = CHECKSUMS)), "have no identity-guard_0.1.0_linux_arm64.rpm")
    # a file of the project that is another one
    other = CHECKSUMS.replace(SUM, "c" * 64)
    assert.fails(lambda: software(a(), P, settings({}, "dist/" + DEB, checksums = other)), "does not have the sum")
    assert.eq(len(scripts()), 1)

def test_install(ctx):
    world()
    assert.true(install(a(), P, settings(config(), DEB)))
    assert.eq([s[0] for s in scripts()], ["package.sh"])
    assert.eq([c.args["src"] for c in mock.calls("file.copy")], [DEB, "bin/agent-amd64"])
    written = mock.calls("file.content")[0].args
    assert.eq(written["mode"], "0600")
    assert.true("{}" in written["validate"])
    data = json.decode(written["data"])
    assert.eq(data["processes"], {"agent": {"path": "/opt/identity-guard/agent", "sha256": SUM}, "tool": {"path": "/opt/tool", "dynamic": True, "sha256": SUM}})
    assert.eq(len(mock.calls("service.restart")), 1)
    assert.eq(mock.calls("system.reboot"), [])

def test_install_again(ctx):
    world(changed = False)
    assert.true(not install(a(), P, settings(config(), DEB)))
    assert.eq(mock.calls("service.restart"), [])

def test_install_after_one_that_was_cut_off(ctx):
    world(changed = False, lines = "0.1.0\nactive\nIn force since 2027.\nThe configuration has changed since. Restart the service to put it into force.\n")
    assert.true(install(a(), P, settings(config(), DEB)))
    assert.eq(len(mock.calls("service.restart")), 1)

def test_install_without_programs(ctx):
    world()
    install(a(), P, settings(config(processes = {}, policies = []), DEB))
    assert.eq([s[0] for s in scripts()], ["package.sh"])
    assert.eq(mock.calls("file.copy")[1:], [])

def test_kernel(ctx):
    world(lsm = "lockdown,apparmor")
    assert.fails(lambda: install(a(), P, settings(config(), DEB)), "allow it with restart")
    assert.eq(scripts(), [])
    # another boot loader: the parameter did not get to the kernel
    assert.fails(lambda: install(a(), P, settings(config(), DEB, restart = True)), "another boot loader")
    assert.eq(scripts(), [("parameter.sh", [])])
    assert.eq(len(mock.calls("system.reboot")), 1)
    assert.eq(mock.calls("file.content"), [])

def test_status(ctx):
    world(lines = "0.1.0\nactive\nIn force since 2027.\n\nADDRESS\n")
    got = status(a())
    assert.eq((got.version, got.running, got.policies), ("0.1.0", True, "In force since 2027.\n\nADDRESS"))
    world(lines = "0.1.0\ninactive\nidentity-guard: no policies are in force\n")
    assert.true(not status(a()).running)
    world(lines = "")
    assert.eq(status(a()).version, "")

def test_uninstall(ctx):
    world()
    uninstall(a())
    assert.eq(mock.calls("pkg.package")[0].args["state"], "absent")
    assert.eq(scripts(), [])
    uninstall(a(), data = True)
    assert.eq(scripts(), [("remove.sh", ["/opt/identity-guard"])])
