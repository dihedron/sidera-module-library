"""Tests of certs/certs.star against mocked operations.

sidera course test certs
"""

load("//certs/certs.star", "UNKNOWN", "authority", "certificate", "password", "same_authority")

def world(openssl = True, key = True, other = [], signed = "PEM", again = False):
    """A project and hosts: whether openssl and the key are there, the hosts that
    trust another CA, and whether a password is still missing after it was made."""
    def query(c):
        src = c.args["src"]
        if src == "certs/scripts/other.sh":
            return {"returns": {"stdout": "other\n" if c.host in other else ""}}
        if src == "certs/scripts/public.sh":
            return {"returns": {"stdout": "PUBLIC of " + c.host if key else ""}}
        return {"returns": {"exit_code": 0 if openssl else 1}}

    mock.op("cmd.query", answer = query)
    mock.op("cmd.ensure")
    mock.op("pkg.package")
    mock.op("local.write")
    mock.op("local.ca", returns = {"certificate": "CA PEM"})
    mock.op("local.certificate", returns = {"certificate": signed})
    mock.op("local.password", answer = lambda c: {"changed": again or len(mock.calls("local.password")) == 1})

CA = struct(dir = "secrets/x", pem = "CA PEM")

def signed(**kw):
    return certificate(host("a", address = "10.0.0.1"), CA, "/etc/x/server.key", "root", "x", "0640", ["10.0.0.1"], **kw)

def test_authority(ctx):
    world()
    assert.eq(authority("secrets", "x"), CA)
    assert.eq({c.args["dest"]: c.args["content"] for c in mock.calls("local.write")}, {"secrets/.gitignore": "*\n"})
    assert.eq([(c.args["dest"], c.args["name"]) for c in mock.calls("local.ca")], [("secrets/x/ca", "x CA")])

def test_a_gitignore_of_somebody(ctx):
    world()
    mock.op("local.write", fails = "local_file", message = "it is there and differs")
    assert.eq(authority("secrets", "x"), CA)

def test_same_authority(ctx):
    world()
    same_authority([host("a")], "/etc/x/ca.crt", CA)
    world(other = ["b"])
    assert.fails(lambda: same_authority([host("a"), host("b")], "/etc/x/ca.crt", CA), "b: another CA made the cluster, not the one in secrets/x")

def test_certificate(ctx):
    world()
    assert.eq(signed(), "PEM")
    assert.eq(mock.calls("cmd.ensure")[0].args["args"], ["/etc/x/server.key", "root", "x", "0640"])
    args = mock.calls("local.certificate")[0].args
    assert.eq([args[k] for k in ["dest", "ca", "public_key", "name", "addresses"]], ["secrets/x/a.crt", "secrets/x/ca", "PUBLIC of a", "a", ["10.0.0.1"]])
    assert.eq(mock.calls("pkg.package"), [])

def test_a_certificate_for_more_names(ctx):
    world()
    signed(names = ["id.example.org"])
    assert.eq(mock.calls("local.certificate")[0].args["names"], ["id.example.org"])

def test_openssl_is_installed(ctx):
    world(openssl = False)
    signed()
    assert.eq([c.args["name"] for c in mock.calls("pkg.package")], ["openssl"])

def test_nothing_to_sign_in_a_simulation(ctx):
    world(key = False)
    assert.eq(signed(), UNKNOWN)
    assert.eq(mock.calls("local.certificate"), [])

def test_password(ctx):
    world()
    assert.eq(password(CA, "admin.password").ref, "file:secrets/x/admin.password")
    # Git ignores it, though nobody has made a CA
    assert.eq([c.args["dest"] for c in mock.calls("local.write")], ["secrets/.gitignore"])

def test_no_password_in_a_simulation(ctx):
    # it would be made again by a second call, as the first made nothing
    world(again = True)
    assert.eq(password(CA, "admin.password"), None)
