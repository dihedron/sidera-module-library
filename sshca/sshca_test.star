"""Tests of sshca/sshca.star against mocked operations.

sidera course test sshca
"""

load("//sshca/sshca.star", "certificate_login", "no_passwords", "no_trust", "trust")

KEY = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINB9DezyqV6JoP48fXtKIfXLYz2q2GTrQYxw8ptXFJwx"

def target():
    return host("a", address = "10.0.0.1", port = 2222, user = "deploy", groups = ["linux"], password = secret("env:PW"))

def world(how = "publickey ssh-ed25519-cert-v01@openssh.com\n", changed = False):
    mock.op("cmd.query", returns = {"stdout": how})
    mock.op("cmd.ensure", changed = changed)
    mock.op("file.content", changed = changed)
    mock.op("file.absent", changed = changed)

def configured():
    return [(c.args["args"], c.args["env"]["TEXT"], c.options["_become"]) for c in mock.calls("cmd.ensure") if "TEXT" in c.args["env"]]

def problem():
    """What the last sign-in was found to lack; on a host, that fails."""
    return [c.args["env"]["PROBLEM"] for c in mock.calls("cmd.ensure") if "PROBLEM" in c.args["env"]][-1]

def test_trust(ctx):
    world(changed = True)
    assert.true(trust(target(), [KEY, KEY + " the next one"]))
    assert.eq(mock.calls("file.content")[0].args["data"], KEY + "\n" + KEY + " the next one\n")
    assert.eq(configured(), [(
        ["ca", "trustedusercakeys /etc/ssh/sidera_ca.pub", "exposeauthinfo yes"],
        "TrustedUserCAKeys /etc/ssh/sidera_ca.pub\nExposeAuthInfo yes",
        "root",
    )])
    world()
    assert.true(not trust(target(), [KEY]))

def test_trust_refused(ctx):
    world()
    for keys in [[], KEY, None]:
        assert.fails(lambda: trust(target(), keys), "at least one public key")
    for key in ["ssh-ed25519", "a " + KEY, KEY + "\n" + KEY, "ssh-ed25519-cert-v01@openssh.com AAAAx", "cert-authority " + KEY, 7]:
        assert.fails(lambda: trust(target(), [key]), "want a type and a public key")
    assert.eq(mock.calls("file.content"), [])

def test_certificate_login(ctx):
    world()
    certificate_login(target())
    c = mock.calls("cmd.query")[0]
    # another connection, to the same place
    assert.eq(c.host, "a-certificate")
    assert.eq(problem(), "")
    for how in ["none\n", "publickey ssh-ed25519\n", "password \n"]:
        world(how)
        certificate_login(target())
        assert.contains(problem(), "not with a certificate")
    mock.op("cmd.query", fails = "unreachable", message = "refuses the login")
    certificate_login(target())
    assert.contains(problem(), "refuses the login")

def test_no_passwords(ctx):
    world(changed = True)
    assert.true(no_passwords(target()))
    assert.eq(configured(), [(
        ["passwords", "passwordauthentication no", "kbdinteractiveauthentication no"],
        "PasswordAuthentication no\nKbdInteractiveAuthentication no",
        "root",
    )])

def test_no_passwords_without_a_way_in(ctx):
    world("publickey ssh-ed25519\n")
    mock.op("cmd.ensure", fails = "precondition", message = "not with a certificate")
    assert.fails(lambda: no_passwords(target()), "not with a certificate")
    assert.eq(configured(), [])

def test_no_trust(ctx):
    world("publickey ssh-ed25519\n", changed = True)
    assert.true(no_trust(target()))
    assert.eq(configured(), [(["passwords"], "", "root"), (["ca"], "", "root")])

def test_no_trust_locks_nobody_out(ctx):
    world()
    assert.fails(lambda: no_trust(target()), "would lock itself out")
    assert.eq(mock.calls("cmd.ensure"), [])
