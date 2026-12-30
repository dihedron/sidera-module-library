"""Tests of ssh/ssh.star against mocked operations.

sidera course test ssh
"""

load("//ssh/ssh.star", "known_host", "no_known_host")

KEY = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINB9DezyqV6JoP48fXtKIfXLYz2q2GTrQYxw8ptXFJwx"

def target():
    return host("a", address = "10.0.0.1", user = "deploy")

def last():
    c = mock.calls("cmd.ensure")[-1]
    return c.args["args"], c.args["env"], c.options["_become"]

def test_known_host(ctx):
    mock.op("cmd.ensure", changed = True)
    assert.true(known_host(target(), "Git.Example.org", [KEY, KEY + " a comment"]))
    assert.eq(last(), (["/etc/ssh/ssh_known_hosts", "git.example.org"], {"KEYS": KEY + "\n" + KEY + " a comment"}, "root"))
    known_host(target(), "10.0.0.7", [KEY], port = 2222, user = "shop")
    assert.eq(last(), (["own", "[10.0.0.7]:2222"], {"KEYS": KEY}, "shop"))
    known_host(target(), "fd42::7", [KEY], user = "deploy")
    args, _, become = last()
    assert.eq(args, ["own", "fd42::7"])
    assert.true(not become)

def test_no_known_host(ctx):
    mock.op("cmd.ensure", changed = False)
    assert.true(not no_known_host(target(), "git.example.org"))
    assert.eq(last(), (["/etc/ssh/ssh_known_hosts", "git.example.org"], {"KEYS": ""}, "root"))

def test_refused(ctx):
    mock.op("cmd.ensure", changed = True)
    for name in ["*.example.org", "a,b", "", "a b", "-a", "!a", "[a]:22"]:
        assert.fails(lambda: known_host(target(), name, [KEY]), "name or the address of one host")
    for keys in [[], KEY, None]:
        assert.fails(lambda: known_host(target(), "a", keys), "at least one key")
    for key in ["git.example.org " + KEY, "ssh-ed25519", KEY + "\nb " + KEY, 7]:
        assert.fails(lambda: known_host(target(), "a", [key]), "without the name of the host")
    assert.fails(lambda: known_host(target(), "a", [KEY], port = 0), "from 1 to 65535")
    assert.fails(lambda: known_host(target(), "a", [KEY], user = "a b"), "not the name of an account")
    assert.eq(mock.calls("cmd.ensure"), [])
