"""Tests of git/git.star against mocked operations.

sidera course test git
"""

load("//git/git.star", "checkout")

URL = "https://github.com/example/shop.git"
SSH = "ssh://git@Git.example.org:2222/shop.git"
KEY = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINB9DezyqV6JoP48fXtKIfXLYz2q2GTrQYxw8ptXFJwx"

def world(looks = ["aaa ok\n", "bbb ok\n"], changed = True, like = "ubuntu\ndebian\n"):
    """A host where look.sh says these things, one after the other."""
    said = list(looks)
    def query(c):
        if c.args["src"] == None:
            return {"returns": {"stdout": like}}
        return {"returns": {"stdout": said.pop(0)}}
    mock.op("cmd.query", answer = query)
    mock.op("cmd.ensure", changed = changed)
    mock.op("pkg.package", changed = True)
    mock.op("file.directory", changed = True)

def make(**kw):
    return checkout(host("a", address = "10.0.0.1", user = "deploy"), **(dict(url = URL, dest = "/srv/shop", ref = "v2.4.1", user = "shop") | kw))

def ran():
    return mock.calls("cmd.ensure")[-1]

def test_https(ctx):
    world()
    c = make(token = secret("env:TOKEN"), token_user = "deploy-7")
    assert.eq((c.changed, c.before, c.after), (True, "aaa", "bbb"))
    assert.eq(ran().args["args"], [URL, "/srv/shop", "v2.4.1", "no", "no"])
    assert.eq(ran().args["env"], {"NAME": "deploy-7", "HOSTS": ""})
    assert.eq(list(ran().args["secret_env"]), ["TOKEN"])
    assert.eq(ran().options["_become"], "shop")
    assert.eq(mock.calls("pkg.package") + mock.calls("file.directory"), [])

def test_unchanged(ctx):
    world(["aaa ok\n"], changed = False)
    c = make(discard = True, submodules = True, user = "deploy")
    assert.eq((c.changed, c.before, c.after), (False, "aaa", "aaa"))
    assert.eq(ran().args["args"][3:], ["yes", "yes"])
    assert.true(not ran().options["_become"])

def test_ssh(ctx):
    world(["none root git ssh\n", "bbb ok\n"], like = "\"almalinux\"\n\"rhel centos fedora\"\n")
    c = make(url = SSH, ssh_key = secret("env:KEY"), host_keys = [KEY, KEY])
    assert.eq((c.changed, c.before, c.after), (True, "", "bbb"))
    assert.eq(ran().args["env"]["HOSTS"], "[git.example.org]:2222 %s\n[git.example.org]:2222 %s" % (KEY, KEY))
    assert.eq(list(ran().args["secret_env"]), ["KEY"])
    assert.eq([c.args["name"] for c in mock.calls("pkg.package")], ["git", "openssh-clients"])
    made = mock.calls("file.directory")[0]
    assert.eq((made.args["path"], made.args["owner"], made.options["_become"]), ("/srv/shop", "shop", "root"))

def test_ssh_client(ctx):
    world(["aaa ok ssh\n", "aaa ok\n"], changed = False)
    make(url = "ssh://git@git.example.org:22/shop.git", host_keys = [KEY])
    assert.eq(ran().args["env"]["HOSTS"], "git.example.org " + KEY)
    assert.eq([c.args["name"] for c in mock.calls("pkg.package")], ["openssh-client"])

def test_refused(ctx):
    world()
    for url in ["http://a.org/b", "git://a.org/b", "file:///b", "ext::sh -c id", "git@a.org:b.git", "https://a.org", "https://-a.org/b", "https://a.org/b?c", "ssh://-oProxyCommand=x/b"]:
        assert.fails(lambda: make(url = url), "want https://SERVER/PATH")
    assert.fails(lambda: make(url = "https://me@a.org/b"), "a user goes in token_user")
    for dest in ["srv/shop", "/srv/shop/", "/srv/../etc", "/", "/srv/a b"]:
        assert.fails(lambda: make(dest = dest), "want a full path")
    for ref in ["", "-f", "a..b", "a b", "a^{}", "a:b"]:
        assert.fails(lambda: make(ref = ref), "want a tag, a branch or a commit")
    for user in ["root", "", "a b", "-u"]:
        assert.fails(lambda: make(user = user), "and not root")
    assert.fails(lambda: make(token_user = "a\nb"), "without blanks")
    assert.fails(lambda: make(url = SSH, host_keys = ["git.example.org " + KEY]), "without the name of the server")
    assert.fails(lambda: make(host_keys = [KEY]), "for an ssh address")
    assert.fails(lambda: make(ssh_key = secret("env:KEY")), "for an ssh address")
    assert.fails(lambda: make(url = SSH, host_keys = [KEY], token = secret("env:TOKEN")), "for an https address")
    assert.fails(lambda: make(url = SSH, ssh_key = secret("env:KEY")), "never taken on trust")
    assert.eq(mock.calls("cmd.ensure"), [])
