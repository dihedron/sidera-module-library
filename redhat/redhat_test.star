"""Tests of redhat/redhat.star against mocked operations.

sidera course test redhat
"""

load("//redhat/redhat.star", "key", "lock", "no_key", "no_repository", "no_stream", "repository", "rpm", "stream", "unlock")

def a():
    return host("a", address = "10.0.0.1")

KEY = "-----BEGIN PGP PUBLIC KEY BLOCK-----\n"

def world(text = KEY, changed = False, versions = [], plugin = False):
    """A host: the text of the key in the project, whether anything differs, the
    versions of a package that are installed, and whether versionlock is missing."""
    mock.op("local.read", returns = {"content": text})
    for op in ["file.absent", "file.content", "file.copy"]:
        mock.op(op, changed = changed)
    mock.op("file.tempdir", returns = {"path": "/tmp/x"}, changed = True)
    mock.op("pkg.package", changed = plugin)
    mock.op("cmd.ensure", changed = changed)
    mock.op("cmd.query", returns = {"stdout": "\n".join(versions) + "\n", "exit_code": 0 if versions else 1})

def shop(**kw):
    given = dict(name = "shop", title = "Our shop", baseurl = "https://rpm.example.com/el$releasever/$basearch", key = "keys/shop.asc")
    given.update(kw)
    return repository(a(), **given)

def scripts():
    """The scripts that ran if needed, with their arguments."""
    return [(c.args["src"], c.args["args"]) for c in mock.calls("cmd.ensure")]

def test_repository(ctx):
    world(changed = True)
    assert.true(shop())
    c = mock.calls("file.content")[0]
    assert.eq((c.args["path"], c.args["mode"]), ("/etc/yum.repos.d/shop.repo", "0644"))
    assert.eq(c.args["data"].split("\n")[3:], [
        "[shop]",
        "name=Our shop",
        "baseurl=https://rpm.example.com/el$releasever/$basearch",
        "enabled=1",
        "gpgcheck=1",
        "repo_gpgcheck=0",
        "gpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-shop",
        "",
    ])
    assert.eq([c.args["dest"] for c in mock.calls("file.copy")], ["/etc/pki/rpm-gpg/RPM-GPG-KEY-shop"])
    # a key that rpm has already may have been extended
    assert.eq(scripts(), [("redhat/scripts/key.sh", ["update"]), ("redhat/scripts/refresh.sh", ["shop"])])

def test_a_repository_that_is_there(ctx):
    world()
    assert.true(not shop(baseurl = "", metalink = "https://mirrors.example.com/list?repo=shop&arch=$basearch"))
    data = mock.calls("file.content")[0].args["data"]
    assert.contains(data, "\nmetalink=https://mirrors.example.com/list?repo=shop&arch=$basearch\n")
    assert.true("baseurl" not in data)

def test_a_password(ctx):
    world()
    shop(user = "web", password = secret("env:RPM_PASSWORD"))
    c = mock.calls("file.content")[0]
    assert.eq(c.args["mode"], "0600")
    assert.eq(type(c.args["secret_data"]), "secret")

def test_repository_refuses(ctx):
    world()
    password = secret("env:RPM_PASSWORD")
    for given, message in [
        ({"name": "a/b"}, "name"),
        ({"title": "Shop\ngpgcheck=0"}, "title"),
        ({"title": ""}, "title"),
        ({"baseurl": "https://rpm.example.com/\ngpgcheck=0"}, "address"),
        ({"baseurl": "https://web:pw@rpm.example.com/"}, "without a user"),
        ({"baseurl": ""}, "baseurl or metalink"),
        ({"metalink": "https://x.example.com"}, "baseurl or metalink"),
        ({"user": "web"}, "go together"),
        ({"password": password}, "go together"),
        ({"user": "web", "password": "text"}, "must be a secret"),
        ({"user": "a\nb", "password": password}, "user"),
        ({"user": "web", "password": password, "baseurl": "http://rpm.example.com"}, "in the clear"),
    ]:
        assert.fails(lambda: shop(**given), message)
    assert.eq(mock.calls("file.copy") + mock.calls("file.content") + mock.calls("cmd.ensure"), [])

def test_no_repository(ctx):
    world(changed = True)
    assert.true(no_repository(a(), "shop"))
    assert.eq([c.args["path"] for c in mock.calls("file.absent")], ["/etc/yum.repos.d/shop.repo", "/etc/pki/rpm-gpg/RPM-GPG-KEY-shop"])

def test_keys(ctx):
    world(changed = True)
    assert.true(key(a(), "keys/shop.asc"))
    assert.true(no_key(a(), "keys/shop.asc"))
    assert.eq(scripts(), [("redhat/scripts/key.sh", ["import"]), ("redhat/scripts/key.sh", ["remove"])])
    assert.eq(mock.calls("cmd.ensure")[0].args["env"], {"KEY": KEY})
    for text, message in [("-----BEGIN PGP PRIVATE KEY BLOCK-----", "private key"), ("mQINBE6X", "not a public key as text")]:
        world(text = text)
        assert.fails(lambda: key(a(), "keys/shop.asc"), message)
        assert.fails(shop, message)

def test_lock(ctx):
    world(changed = True)
    assert.true(lock(a(), ["shop", "bash"]))
    assert.true(unlock(a(), ["shop"]))
    assert.eq([c.args["name"] for c in mock.calls("pkg.package")], ["python3-dnf-plugin-versionlock"])
    assert.eq(scripts(), [("redhat/scripts/lock.sh", ["shop", "bash"]), ("redhat/scripts/unlock.sh", ["shop"])])
    assert.fails(lambda: lock(a(), ["*"]), "package")

def test_lock_nothing(ctx):
    world(plugin = True)
    assert.true(not lock(a(), []))
    assert.true(not unlock(a(), []))
    assert.eq(mock.calls("pkg.package"), [])
    # the plugin alone is a change
    assert.true(lock(a(), ["shop"]))

def test_rpm(ctx):
    world(versions = ["1.4.1", "1.4.1-1", "0:1.4.1-1"])
    assert.true(rpm(a(), "dist/shop.rpm", "shop", "1.4.2"))
    assert.eq([c.args["dest"] for c in mock.calls("file.copy")], ["/tmp/x/package.rpm"])
    assert.eq(scripts(), [("redhat/scripts/rpm.sh", ["/tmp/x/package.rpm", "shop", "1.4.2"])])

def test_an_rpm_that_is_there(ctx):
    for version in ["1.4.2", "1.4.2-3.el9", "0:1.4.2-3.el9"]:
        world(versions = ["1.4.2", "1.4.2-3.el9", "0:1.4.2-3.el9"])
        assert.true(not rpm(a(), "dist/shop.rpm", "shop", version))
        assert.eq(mock.calls("file.copy"), [])
    world()
    assert.true(rpm(a(), "dist/shop.rpm", "shop", "1.4.2"), "none is installed")
    assert.fails(lambda: rpm(a(), "dist/shop.rpm", "shop", "1 2"), "version")

def test_stream(ctx):
    world(changed = True, versions = ["9"])
    assert.true(stream(a(), "postgresql", "16"))
    assert.true(stream(a(), "postgresql", "18", switch = True))
    assert.true(no_stream(a(), "postgresql"))
    script = "redhat/scripts/stream.sh"
    assert.eq(scripts(), [(script, ["postgresql", "16", "no"]), (script, ["postgresql", "18", "yes"]), (script, ["postgresql", "", "no"])])
    assert.fails(lambda: stream(a(), "postgresql", "16 --all"), "stream")
    assert.fails(lambda: stream(a(), "postgresql", ""), "stream")
    assert.fails(lambda: stream(a(), "a:b", "16"), "name")
    for major in ["10", ""]:
        world(versions = [major])
        assert.fails(lambda: stream(a(), "postgresql", "16"), "have streams")
        assert.fails(lambda: no_stream(a(), "postgresql"), "have streams")
