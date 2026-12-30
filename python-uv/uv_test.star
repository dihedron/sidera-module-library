"""Tests of python-uv/uv.star against mocked operations.

sidera course test python-uv
"""

load("//python-uv/uv.star", "UV", "UV_SHA256", "environment", "no_tool", "project", "tool", "uv")

A = "a" * 64

def world(look = UV + " x86_64 ours ok\n", changed = False, text = "a==1 --hash=sha256:" + A):
    """A host where look.sh says this."""
    mock.op("cmd.query", returns = {"stdout": look})
    mock.op("cmd.ensure", changed = changed)
    mock.op("local.read", returns = {"content": text})
    for op in ["file.directory", "file.copy", "file.unpack", "file.link", "file.absent", "pkg.package"]:
        mock.op(op, changed = True)
    mock.op("file.download", changed = True)

def target():
    return host("a", address = "10.0.0.1", user = "deploy")

def ran():
    return mock.calls("cmd.ensure")[-1]

def test_uv_there(ctx):
    for have in [UV, "0.99.0", "1.0.0"]:
        world(have + " x86_64 other ok\n")
        assert.true(not uv(target()))
    assert.eq(mock.calls("file.download"), [])

def test_uv_missing(ctx):
    world("none aarch64 other ok tar\n")
    assert.true(uv(target()))
    got = mock.calls("file.download")[0].args
    assert.true(got["url"].endswith("/%s/uv-aarch64-unknown-linux-musl.tar.gz" % UV))
    assert.eq(got["sha256"], UV_SHA256["aarch64"])
    link = mock.calls("file.link")[0].args
    assert.eq((link["path"], link["target"], link["force"]), ("/usr/local/bin/uv", "/opt/uv/%s/uv" % UV, False))
    assert.eq(mock.calls("pkg.package")[0].args["name"], "tar")

def test_uv_old(ctx):
    world("0.4.1 x86_64 ours ok\n")
    assert.true(uv(target()))
    assert.true(not mock.calls("file.link")[0].args["force"])
    world("0.4.1 x86_64 other ok\n")
    assert.fails(lambda: uv(target()), "which this module did not install")
    assert.true(uv(target(), version = UV))
    assert.true(mock.calls("file.link")[-1].args["force"])

def test_uv_version(ctx):
    world(UV + " x86_64 ours ok\n")
    assert.true(uv(target(), version = "0.99.1", sha256 = {"x86_64": A}))
    assert.eq(mock.calls("file.download")[0].args["sha256"], A)
    world("0.99.1 x86_64 ours ok\n")
    assert.true(not uv(target(), version = "0.99.1", sha256 = {"x86_64": A}))
    world("none riscv64 other ok\n")
    assert.fails(lambda: uv(target()), "no checksum of uv")
    assert.fails(lambda: uv(target(), version = "0.4.1"), "the oldest that will do")
    assert.fails(lambda: uv(target(), version = "0.99.1"), "want its checksums")
    assert.fails(lambda: uv(target(), sha256 = {"x86_64": A}), "goes with a version")
    assert.fails(lambda: uv(target(), version = "0.99.1", sha256 = {"x86_64": "abc"}), "want 64 characters")
    assert.fails(lambda: uv(target(), version = "latest"), "want a version")

def test_project(ctx):
    world()
    assert.true(not project(target(), path = "/srv/shop", user = "shop", python = "3.13", groups = ["docs", "dev"], extras = ["fast"], build = True))
    assert.eq(ran().args["args"], ["/srv/shop", "3.13", "yes", "docs dev", "fast", "", ""])
    assert.eq(ran().options["_become"], "shop")
    assert.eq(mock.calls("file.copy") + mock.calls("file.directory"), [])

def test_project_src(ctx):
    world(UV + " x86_64 ours root\n")
    assert.true(project(target(), path = "/srv/shop", user = "shop", src = "shop", index = "lab", index_user = "ci", index_password = secret("env:PYPI")))
    assert.eq([(c.args["src"], c.args["dest"], c.options["_become"]) for c in mock.calls("file.copy")], [
        ("shop/pyproject.toml", "/srv/shop/pyproject.toml", "shop"),
        ("shop/uv.lock", "/srv/shop/uv.lock", "shop"),
    ])
    assert.eq(mock.calls("file.directory")[0].args["owner"], "shop")
    assert.eq(ran().args["args"][5:], ["lab", "ci"])
    assert.eq(list(ran().args["secret_env"]), ["PASSWORD"])

def test_environment(ctx):
    world()
    assert.true(not environment(target(), path = "/srv/venv", user = "deploy", requirements = "r.txt"))
    assert.eq(ran().args["args"], ["/srv/venv", "a==1 --hash=sha256:" + A, "", "yes", "no", "", ""])
    assert.true(not ran().options["_become"])
    world(UV + " x86_64 ours root\n")
    assert.true(environment(target(), path = "/srv/venv", user = "shop", packages = ["a==1"], python = "3.13.2"))
    assert.eq(ran().args["args"][1:4], ["a==1", "3.13.2", "no"])
    world(text = "a==1")
    assert.fails(lambda: environment(target(), path = "/srv/venv", user = "shop", requirements = "r.txt"), "a has no --hash")
    world(text = "#\n")
    assert.fails(lambda: environment(target(), path = "/srv/venv", user = "shop", requirements = "r.txt"), "names no package")

def test_tool(ctx):
    world(changed = True)
    assert.true(tool(target(), "httpie", "3.2.4", python = "3.13"))
    assert.eq((ran().args["args"], ran().options["_become"]), (["httpie", "3.2.4", "3.13"], "root"))
    assert.true(no_tool(target(), "httpie"))
    assert.eq(ran().args["args"], ["httpie", "", ""])

def test_refused(ctx):
    world()
    for path in ["srv/x", "/srv/x/", "/srv/../x", "/", "/srv/a b", "/srv/a:b"]:
        assert.fails(lambda: project(target(), path = path, user = "shop"), "path")
    for user in ["root", "", "-u"]:
        assert.fails(lambda: project(target(), path = "/srv/x", user = user), "user")
    for python in ["3", "2.7", "python3.13", "3.13t", ">=3.9"]:
        assert.fails(lambda: tool(target(), "a", "1", python = python), "python")
    for name in ["-x", "a b", "$(id)", ""]:
        assert.fails(lambda: project(target(), path = "/srv/x", user = "shop", groups = [name]), "group or extra")
        assert.fails(lambda: tool(target(), name, "1"), "name")
    for version in ["", ">=1", "1 2", "-1"]:
        assert.fails(lambda: tool(target(), "a", version), "want an exact version")
    assert.fails(lambda: project(target(), path = "/srv/x", user = "shop", index = "lab"), "go together")
    assert.fails(lambda: project(target(), path = "/srv/x", user = "shop", index = "https://a.org", index_user = "a", index_password = secret("env:P")), "the name that pyproject.toml gives")
    assert.fails(lambda: environment(target(), path = "/srv/x", user = "shop"), "or packages, a list")
    assert.fails(lambda: environment(target(), path = "/srv/x", user = "shop", packages = ["a"]), "an exact version")
    assert.fails(lambda: environment(target(), path = "/srv/x", user = "shop", packages = ["a==1"], index = "http://a.org"), "want an https address")
    assert.fails(lambda: environment(target(), path = "/srv/x", user = "shop", packages = ["a==1"], index_user = "a"), "go together")
    assert.eq(mock.calls("cmd.ensure"), [])
