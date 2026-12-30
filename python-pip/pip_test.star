"""Tests of python-pip/pip.star against mocked operations.

sidera course test python-pip
"""

load("//python-pip/pip.star", "environment")

A, B = "a" * 64, "b" * 64
FILE = """#
# written by pip-compile
#
gunicorn[gevent]==23.0.0 \\
    --hash=sha256:%s \\
    --hash=sha256:%s
    # via -r requirements.in
packaging==24.2 ; python_version >= "3.9" \\
    --hash=sha256:%s
""" % (A, B, A)
LINES = "gunicorn[gevent]==23.0.0 --hash=sha256:%s --hash=sha256:%s\npackaging==24.2 ; python_version >= \"3.9\" --hash=sha256:%s" % (A, B, A)

def world(look = "ok\n", text = FILE, like = "debian\n", changed = False):
    """A host where look.sh says this, and a file of requirements with this text."""
    mock.op("cmd.query", answer = lambda c: {"returns": {"stdout": like if c.args["src"] == None else look}})
    mock.op("local.read", returns = {"content": text})
    mock.op("cmd.ensure", changed = changed)
    mock.op("pkg.package", changed = True)
    mock.op("file.directory", changed = True)

def make(**kw):
    return environment(host("a", address = "10.0.0.1", user = "deploy"), **(dict(path = "/srv/shop/venv", user = "shop") | kw))

def ran():
    return mock.calls("cmd.ensure")[-1]

def test_file(ctx):
    world()
    assert.true(not make(requirements = "shop/requirements.txt"))
    assert.eq(ran().args["args"], ["/srv/shop/venv", LINES, "yes", "no", "", ""])
    assert.eq(ran().options["_become"], "shop")
    assert.eq(mock.calls("pkg.package") + mock.calls("file.directory"), [])

def test_packages(ctx):
    world(changed = True)
    assert.true(make(packages = ["httpie == 3.2.4", "uvicorn[standard]==0.34.0"], user = "deploy", build = True, index = "https://pypi.example.org/simple", index_user = "ci", index_password = secret("env:PYPI")))
    assert.eq(ran().args["args"], ["/srv/shop/venv", "httpie == 3.2.4\nuvicorn[standard]==0.34.0", "no", "yes", "https://pypi.example.org/simple", "ci"])
    assert.eq(list(ran().args["secret_env"]), ["PASSWORD"])
    assert.true(not ran().options["_become"])

def test_new_host(ctx):
    world(look = "root missing\n")
    assert.true(make(packages = ["a==1"]))
    assert.eq([c.args["name"] for c in mock.calls("pkg.package")], ["python3", "python3-venv"])
    assert.eq(mock.calls("file.directory")[0].args["owner"], "shop")

def test_new_host_without_apt(ctx):
    world(look = "ok missing\n", like = '"almalinux"\n"rhel centos fedora"\n')
    assert.true(make(packages = ["a==1"]))
    assert.eq([c.args["name"] for c in mock.calls("pkg.package")], ["python3"])

def test_requirements_refused(ctx):
    for text, why in [
        ("a>=1", "an exact version"),
        ("a", "an exact version"),
        ("a==1.*", "an exact version"),
        ("a @ https://example.org/a.whl", "an exact version"),
        ("a==1 b==2", "an exact version"),
        ("a==1 --hash=md5:aa", "an exact version"),
        ("-r other.txt", "options are not allowed"),
        ("--index-url https://example.org", "options are not allowed"),
        ("a==1", "a has no --hash"),
        ("# nothing\n", "names no package"),
    ]:
        world(text = text)
        assert.fails(lambda: make(requirements = "r.txt"), why)
    world(text = "a==1\n")
    make(requirements = "r.txt", hashes = False)
    assert.eq(ran().args["args"][1:3], ["a==1", "no"])

def test_refused(ctx):
    world()
    for path in ["srv/venv", "/srv/venv/", "/srv/../venv", "/", "/srv/a b", "/srv/a:b"]:
        assert.fails(lambda: make(path = path, packages = ["a==1"]), "want a full path")
    for user in ["root", "", "-u", "a b"]:
        assert.fails(lambda: make(user = user, packages = ["a==1"]), "and not root")
    assert.fails(lambda: make(), "or packages, a list")
    assert.fails(lambda: make(packages = ["a==1"], requirements = "r.txt"), "or packages, a list")
    assert.fails(lambda: make(packages = ["a"]), "an exact version")
    assert.fails(lambda: make(packages = ["--pre"]), "options are not allowed")
    for index in ["http://example.org", "https://me:pw@example.org", "https://-a"]:
        assert.fails(lambda: make(packages = ["a==1"], index = index), "want an https address")
    assert.fails(lambda: make(packages = ["a==1"], index_user = "ci"), "go together")
    assert.fails(lambda: make(packages = ["a==1"], index_user = "ci", index_password = secret("env:PYPI")), "go together")
    assert.eq(mock.calls("cmd.ensure"), [])
