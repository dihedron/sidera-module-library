"""Tests of devstack/devstack.star against mocked operations.

sidera course test devstack
"""

load("//devstack/devstack.star", "CONF", "STACKED", "devstack", "devstack_settings", "local_conf")

SUM = "ab" * 32
IMAGE = {"url": "https://example.org/a.img", "sha256": SUM}
ADDRESS = "10.0.0.10"

def machine(stacked = False, made = ["/opt/stack", "/opt/stack/devstack"], conf = "", version = "24.04", simulated = False):
    """A machine as the course finds it. stack.sh leaves its mark, but in a simulation."""
    done = {"stacked": stacked}
    mock.op("facts.gather", returns = {"os": {"family": "debian", "id": "ubuntu", "version": version, "name": "Ubuntu", "kernel": "Linux", "release": "6", "arch": "x86_64", "hostname": "h"}})

    def stat(c):
        there = done["stacked"] if c.args["path"] == STACKED else c.args["path"] in made
        return {"returns": {"exists": there, "type": "file" if there else "absent"}}

    def ensure(c):
        if c.args["src"].endswith("/stack.sh") and not simulated:
            done["stacked"] = True
        return {"changed": True}

    mock.op("file.stat", answer = stat)
    mock.op("cmd.ensure", answer = ensure)
    mock.op("file.read", answer = lambda c: {"returns": {"text": conf if c.args["path"] == CONF else "c0ffee\n"}})
    for op in ["file.content", "file.copy", "file.directory", "file.fetch", "pkg.package", "service.service", "user.user", "local.password", "local.write"]:
        mock.op(op)

def scripts():
    return [c.args["src"].split("/")[-1] for c in mock.calls("cmd.ensure")]

def test_settings(ctx):
    s = devstack_settings(images = {"ubuntu-24.04": IMAGE}, name = "lab", secrets = ".state")
    assert.eq(s.dir, ".state/lab")
    for wrong, message in [
        (dict(branch = "stable/2026.2; reboot"), "branch"),
        (dict(project = "A"), "project"),
        (dict(project = "demo"), "DevStack's own"),
        (dict(name = "../x"), "name"),
        (dict(images = {"a b": IMAGE}), "image name"),
        (dict(images = {"a": {"url": "https://x"}}), "needs url and sha256"),
        (dict(images = {"a": dict(IMAGE, url = "http://x")}), "over https"),
        (dict(images = {"a": dict(IMAGE, sha256 = "1")}), "not a SHA-256"),
    ]:
        assert.fails(lambda: devstack_settings(**wrong), message)

def test_local_conf(ctx):
    text = local_conf(ADDRESS, "enable_service s-proxy", "x")
    assert.contains(text, "\nHOST_IP=10.0.0.10\n")
    assert.contains(text, "\nADMIN_PASSWORD=x\n")
    assert.contains(text, "\nenable_service s-proxy\n")
    assert.eq(type(local_conf(ADDRESS, "", secret("env:X"))), "secret")

def test_new(ctx):
    machine()
    out = devstack(host("ds", address = ADDRESS), devstack_settings(images = {"ubuntu": IMAGE}))
    assert.eq(scripts(), ["source.sh", "stack.sh", "project.sh", "image.sh"])
    assert.eq(out.auth_url, "https://10.0.0.10/identity/v3")
    assert.eq(out.credential_id, "c0ffee")
    files = {c.args["path"]: c.args for c in mock.calls("file.content")}
    # the passwords are in the file of DevStack only, as a secret
    assert.eq(files["/opt/stack/devstack/local.conf"]["mode"], "0600")
    assert.contains(files[CONF]["data"], "ADMIN_PASSWORD=(hidden)")
    written = [c.args["dest"] for c in mock.calls("local.write")]
    assert.contains(written, "secrets/devstack/connection.json")
    assert.eq(mock.calls("file.fetch")[0].args["dest"], "secrets/devstack/ca.crt")

def test_again(ctx):
    machine(stacked = True, conf = "# branch stable/2026.2\n" + local_conf(ADDRESS, "", "(hidden)"))
    devstack(host("ds", address = ADDRESS), devstack_settings())
    assert.eq(scripts(), ["project.sh"])

def test_other_settings(ctx):
    machine(stacked = True, conf = "# branch stable/2026.1\n" + local_conf(ADDRESS, "", "(hidden)"))
    assert.fails(lambda: devstack(host("ds", address = ADDRESS), devstack_settings()), "make it again")
    assert.eq(scripts(), [])

def test_refused(ctx):
    machine(version = "22.04")
    assert.fails(lambda: devstack(host("ds", address = ADDRESS), devstack_settings()), "takes Ubuntu 24.04")
    machine()
    assert.fails(lambda: devstack(host("ds", address = "ds.example.org"), devstack_settings()), "must be IPv4")

def test_simulation(ctx):
    for there, ran in [([], []), (["/opt/stack"], ["source.sh"]), (["/opt/stack", "/opt/stack/devstack"], ["source.sh", "source.sh", "stack.sh"])]:
        machine(made = there, simulated = True)
        assert.eq(devstack(host("ds", address = ADDRESS), devstack_settings()), None)
        assert.eq(scripts(), ran)
