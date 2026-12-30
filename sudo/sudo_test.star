"""Tests of sudo/sudo.star against mocked operations.

sidera course test sudo
"""

load("//sudo/sudo.star", "no_rule", "rule")

def world(found = "sudo\n", changed = False):
    """A host with sudo or doas, and whether anything differs."""
    mock.op("cmd.query", returns = {"stdout": found})
    mock.op("cmd.ensure", changed = changed)

def make(commands = ["/bin/true"], users = ["deploy"], name = "deploy", **kw):
    return rule(host("a", address = "10.0.0.1"), name, commands, users = users, **kw)

def files():
    """The files written, with their rules; the comment on top is left out."""
    tried, kept = [[(c.args["args"][1], c.args["env"]["TEXT"].split("\n")[1:]) for c in mock.calls("cmd.ensure") if c.args["args"][0] == step] for step in ["try", "keep"]]
    assert.eq(tried, kept)
    return tried

def test_sudo(ctx):
    world(changed = True)
    assert.true(make(["/usr/bin/systemctl restart shop", "/bin/ls"], groups = ["ops"], password = False))
    assert.eq(files(), [("/etc/sudoers.d/sidera-deploy", ['deploy, %ops ALL=(root) NOPASSWD: NOSETENV: /usr/bin/systemctl restart shop, /bin/ls ""'])])
    assert.eq(mock.calls("cmd.query")[0].args["args"], ["rule", "deploy", "/usr/bin/systemctl", "/bin/ls"])
    world()
    assert.true(not make(["ALL"], as_user = "ALL", setenv = True, noexec = True))
    assert.eq(files()[-1][1], ["deploy ALL=(ALL) PASSWD: SETENV: NOEXEC: ALL"])
    assert.eq(mock.calls("cmd.query")[-1].args["args"], ["rule", "deploy"])

def test_doas(ctx):
    world("doas\n", changed = True)
    assert.true(make(["/sbin/rc-service shop restart", "/bin/ls"], groups = ["ops"], password = False))
    assert.eq(files(), [("/etc/doas.d/sidera-deploy.conf", [
        "permit nopass deploy as root cmd /sbin/rc-service args \"shop\" \"restart\"",
        "permit nopass :ops as root cmd /sbin/rc-service args \"shop\" \"restart\"",
        "permit nopass deploy as root cmd /bin/ls args",
        "permit nopass :ops as root cmd /bin/ls args",
    ])])
    make(["ALL"], as_user = "ALL", setenv = True)
    assert.eq(files()[-1][1], ["permit keepenv deploy"])
    make(["/bin/id *"], wildcards = True)
    assert.eq(files()[-1][1], ["permit deploy as root cmd /bin/id"])
    assert.fails(lambda: make(["/bin/id a*"], wildcards = True), "only a star")
    assert.fails(lambda: make(noexec = True), "no noexec")

def test_moves(ctx):
    world("sudo\nold /etc/doas.d/sidera-deploy.conf\nold /etc/sudoers.d/sidera-deploy\n")
    make()
    assert.eq([f[0] for f in files()], ["/etc/sudoers.d/sidera-deploy", "/etc/doas.d/sidera-deploy.conf"])
    assert.eq(files()[1][1], [])

def test_escapes(ctx):
    world()
    make(["/bin/a:b --to=x,y"])
    assert.eq(files()[-1][1], [r"deploy ALL=(root) PASSWD: NOSETENV: /bin/a\:b --to\=x\,y"])
    make(["/bin/cat /var/log/*", "/bin/id *"], wildcards = True)
    assert.eq(files()[-1][1], ["deploy ALL=(root) PASSWD: NOSETENV: /bin/cat /var/log/*, /bin/id"])

def test_refuses(ctx):
    world()
    for command in ["", "ls", "bin/ls", "/", "/usr/bin/", "/usr//bin/ls", "/usr/../tmp/x", "/usr/./x", "/bin/l*", "!/bin/sh", "/bin/a\\ b", "/bin/ls\n"]:
        assert.fails(lambda: make([command], wildcards = True), "full path")
    for command, message in [
        ("/bin/ls ", "one blank"),
        ("/bin/ls  a", "one blank"),
        ("/bin/cat /var/log/*", "fits blanks"),
        ("/bin/cat a?", "letters, digits"),
        ("/bin/cat [ab]", "letters, digits"),
        ("/bin/cat ^a$", "letters, digits"),
        ("/bin/cat a\\", "letters, digits"),
        ('/bin/cat ""', "letters, digits"),
        ("/bin/cat #1", "letters, digits"),
        ("/bin/cat a\nroot", "letters, digits"),
        ("/bin/cat a\tb", "letters, digits"),
    ]:
        assert.fails(lambda: make([command]), message)
    for given, message in [
        ({"users": []}, "who may"),
        ({"users": ["ALL"]}, "not the name of an account"),
        ({"users": ["ADMINS"]}, "not the name of an account"),
        ({"users": ["%wheel"]}, "not the name of an account"),
        ({"users": ["a, b"]}, "not the name of an account"),
        ({"users": ["#0"]}, "not the name of an account"),
        ({"groups": ["a b"]}, "not the name of an account"),
        ({"as_user": "root:root"}, "not the name of an account"),
        ({"commands": []}, "empty"),
        ({"commands": ["ALL", "/bin/ls"]}, "all other commands"),
        ({"name": "a.b"}, "name"),
        ({"name": "../x"}, "name"),
    ]:
        assert.fails(lambda: make(**given), message)
    assert.eq(mock.calls("cmd.query"), [])

def test_locked_out(ctx):
    # sidera checks a change as root, so it may notice at either step
    for step in ["try", "keep"]:
        world()
        mock.op("cmd.ensure", answer = lambda c: {"fails": "become_failed", "message": "cannot become root with sudo"} if c.args["args"][0] == step else {"changed": True})
        assert.fails(make, "undoes the change within a minute")
    mock.op("cmd.ensure", fails = "precondition", message = "have a mistake already")
    assert.fails(make, "a mistake already")

def test_no_rule(ctx):
    world("sudo\nold /etc/sudoers.d/sidera-deploy\n", changed = True)
    assert.true(no_rule(host("a"), "deploy"))
    assert.eq(files(), [("/etc/sudoers.d/sidera-deploy", [])])
    world("sudo\n")
    assert.true(not no_rule(host("a"), "deploy"))
    assert.eq(len(files()), 1)
    assert.fails(lambda: no_rule(host("a"), "a/b"), "name")
