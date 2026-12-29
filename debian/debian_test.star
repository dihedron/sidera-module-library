"""Tests of debian/debian.star against mocked operations.

sidera course test debian
"""

load("//debian/debian.star", "answers", "autoremove", "deb", "hold", "no_repository", "repository", "unhold")

def a():
    return host("a", address = "10.0.0.1")

KEY = "-----BEGIN PGP PUBLIC KEY BLOCK-----\n"

def world(key = KEY, changed = False, stdout = "", until = "never"):
    """A host: the text of the key in the project, whether files differ and the
    lists are missing, what the queries say, and until when the key is good."""
    mock.op("local.read", returns = {"content": key})
    for op in ["file.absent", "file.content", "file.copy", "file.directory"]:
        mock.op(op, changed = changed)
    mock.op("file.tempdir", returns = {"path": "/tmp/x"}, changed = True)
    mock.op("cmd.ensure", changed = changed)
    mock.op("cmd.sh", changed = True)
    mock.op("cmd.query", answer = lambda c: {"returns": {"stdout": "%s 1000000000\n" % until if c.args.get("src") == "debian/scripts/expiry.sh" else stdout}})

def shop(**kw):
    given = dict(name = "shop", uris = ["https://apt.example.com/shop/"], suites = ["trixie", "trixie-updates"], key = "keys/shop.asc")
    given.update(kw)
    return repository(a(), **given)

def written(path):
    """The calls that wrote a file."""
    return [c for c in mock.calls("file.content") if c.args["path"] == path]

def scripts(op):
    """The scripts of an operation, with their arguments."""
    return [(c.args["src"], c.args.get("args") or []) for c in mock.calls(op)]

def test_repository(ctx):
    world(changed = True)
    assert.true(shop(components = ["main", "extra"], architectures = ["amd64"]))
    c = written("/etc/apt/sources.list.d/shop.sources")[0]
    assert.eq(c.args["data"].split("\n")[1:], [
        "Types: deb",
        "URIs: https://apt.example.com/shop/",
        "Suites: trixie trixie-updates",
        "Components: main extra",
        "Architectures: amd64",
        "Signed-By: /etc/apt/keyrings/shop.asc",
        "",
    ])
    assert.eq([c.args["dest"] for c in mock.calls("file.copy")], ["/etc/apt/keyrings/shop.asc"])
    assert.eq(scripts("cmd.sh"), [("debian/scripts/forget.sh", ["shop"])])
    assert.eq(scripts("cmd.ensure"), [("debian/scripts/refresh.sh", ["shop"])])

def test_a_repository_that_is_there(ctx):
    world()
    assert.true(not shop())
    # the lists are looked at, and not forgotten
    assert.eq(scripts("cmd.sh"), [])
    assert.eq(len(mock.calls("cmd.ensure")), 1)

def test_a_directory(ctx):
    world()
    shop(suites = ["./"], components = [])
    assert.true("Components" not in written("/etc/apt/sources.list.d/shop.sources")[0].args["data"])
    assert.fails(lambda: shop(suites = ["./"]), "takes no components")
    assert.fails(lambda: shop(components = []), "needs components")

def test_a_password(ctx):
    world()
    shop(user = "web", password = secret("env:APT_PASSWORD"))
    c = written("/etc/apt/auth.conf.d/shop.conf")[0]
    assert.eq(c.args["mode"], "0600")
    assert.eq(type(c.args["secret_data"]), "secret")
    assert.true("web" not in written("/etc/apt/sources.list.d/shop.sources")[0].args["data"])

def test_no_password_any_more(ctx):
    world()
    shop()
    assert.eq([c.args["path"] for c in mock.calls("file.absent")], ["/etc/apt/auth.conf.d/shop.conf"])

def test_repository_refuses(ctx):
    world()
    password = secret("env:APT_PASSWORD")
    for given, message in [
        ({"name": "../x"}, "name"),
        ({"name": "x\n"}, "name"),
        ({"uris": []}, "at least one"),
        ({"uris": ["https://web:pw@apt.example.com/"]}, "without a user"),
        ({"uris": ["https://apt.example.com/\nTrusted: yes"]}, "uri"),
        ({"uris": ["file:/srv"]}, "uri"),
        ({"suites": ["trixie\nTrusted: yes"]}, "suite"),
        ({"components": ["main [trusted=yes]"]}, "component"),
        ({"types": ["rpm"]}, "type"),
        ({"architectures": ["amd64 "]}, "architecture"),
        ({"user": "web"}, "go together"),
        ({"password": password}, "go together"),
        ({"user": "web", "password": "text"}, "must be a secret"),
        ({"user": "a b", "password": password}, "user"),
        ({"user": "web", "password": password, "uris": ["http://apt.example.com"]}, "in the clear"),
    ]:
        assert.fails(lambda: shop(**given), message)
    assert.eq(mock.calls("file.copy") + mock.calls("file.content") + mock.calls("cmd.ensure"), [])

def test_keys(ctx):
    for text, message in [("-----BEGIN PGP PRIVATE KEY BLOCK-----", "private key"), ("mQINBE6X", "not a public key as text")]:
        world(key = text)
        assert.fails(shop, message)
        assert.eq(mock.calls("file.copy"), [])

def test_the_end_of_a_key(ctx):
    for until in ["never", "unknown", "1000086400", "1002505600", "1002592000", "999999999"]:
        world(until = until)
        # it warns at most: apt decides
        assert.true(not shop())
    assert.eq(mock.calls("cmd.query")[0].args["args"], ["/etc/apt/keyrings/shop.asc"])

def test_no_repository(ctx):
    world(changed = True)
    assert.true(no_repository(a(), "shop"))
    # what names the key goes before the key
    assert.eq([c.args["path"] for c in mock.calls("file.absent")], ["/etc/apt/sources.list.d/shop.sources", "/etc/apt/keyrings/shop.asc", "/etc/apt/auth.conf.d/shop.conf"])
    assert.fails(lambda: no_repository(a(), "a/b"), "name")

def test_hold(ctx):
    world(changed = True)
    assert.true(hold(a(), ["shop", "lib:i386"]))
    assert.true(unhold(a(), ["shop"]))
    assert.true(not hold(a(), []))
    assert.eq(scripts("cmd.ensure"), [("debian/scripts/hold.sh", ["hold", "shop", "lib:i386"]), ("debian/scripts/hold.sh", ["unhold", "shop"])])
    assert.fails(lambda: hold(a(), ["--all"]), "package")

def test_answers(ctx):
    world(changed = True)
    assert.true(answers(a(), "postfix", {"postfix/type": "Local only", "postfix/chattr": False}))
    c = mock.calls("cmd.ensure")[0]
    assert.eq(c.args["args"], ["postfix", "2"])
    assert.eq(c.args["env"], {"ANSWERS": "postfix postfix/type string Local only\npostfix postfix/chattr boolean false"})
    assert.true(not answers(a(), "postfix", {}))

def test_secret_answers(ctx):
    world()
    answers(a(), "slapd", {"slapd/domain": "example.com", "slapd/password1": secret("env:LDAP_PASSWORD")})
    c = mock.calls("cmd.ensure")[0]
    assert.eq(type(c.args["secret_env"]["ANSWERS"]), "secret")
    assert.true(not c.args.get("env"))
    assert.fails(lambda: answers(a(), "slapd", {"slapd/x": 3}), "the type int")
    assert.fails(lambda: answers(a(), "slapd", {"slapd/x y": "3"}), "question")

def test_deb(ctx):
    world(stdout = "installed 1.4.1")
    assert.true(deb(a(), "dist/shop.deb", "shop", "1.4.2"))
    assert.eq([(c.args["src"], c.args["dest"]) for c in mock.calls("file.copy")], [("dist/shop.deb", "/tmp/x/package.deb")])
    assert.eq(scripts("cmd.ensure"), [("debian/scripts/deb.sh", ["/tmp/x/package.deb", "shop", "1.4.2"])])

def test_a_deb_that_is_there(ctx):
    world(stdout = "installed 1:1.4.2-3")
    assert.true(not deb(a(), "dist/shop.deb", "shop", "1:1.4.2-3"))
    assert.eq(mock.calls("file.copy"), [])
    # it was removed, but for its configuration
    world(stdout = "config-files 1.4.2")
    assert.true(deb(a(), "dist/shop.deb", "shop", "1.4.2"))
    assert.fails(lambda: deb(a(), "dist/shop.deb", "shop", ""), "version")

def test_autoremove(ctx):
    world(stdout = "libfoo1\nlibbar2\n")
    assert.eq(autoremove(a()), ["libfoo1", "libbar2"])
    assert.eq(scripts("cmd.sh"), [("debian/scripts/autoremove.sh", [])])

def test_nothing_to_autoremove(ctx):
    world()
    assert.eq(autoremove(a()), [])
    assert.eq(mock.calls("cmd.sh"), [])
