"""Tests of iam/main.star against mocked operations.

sidera course test iam
"""

load("//iam/main.star", "ldap", "login")

def params_of(**kw):
    return struct(**dict(dict(
        tls = "pki", domain = "example.org", epel = False, ldap_admin_password = secret("env:LDAP"), keycloak_admin_password = secret("env:KC"),
        keycloak_version = "26.8.4", keycloak_sha256 = "f" * 64, keycloak_url = "", realm = "",
    ), **kw))

def installed():
    mock.op("facts.gather", returns = {"os": {"family": "alpine", "id": "alpine", "version": "3.23", "name": "alpine 3.23", "kernel": "Linux", "release": "6", "arch": "x86_64", "hostname": "h"}})
    mock.op("file.stat", returns = {"exists": False, "type": "absent"})
    for op in ["cmd.ensure", "cmd.query", "file.content", "file.directory", "file.download", "file.unpack", "pkg.package", "service.service", "user.group", "user.user"]:
        mock.op(op)

def written(path):
    return [c.args["data"] for c in mock.calls("file.content") if c.args["path"] == path][0]

def test_ldap(ctx):
    installed()
    ldap(host("ldap1", address = "10.0.0.1"), params_of(), lambda f: "PEM " + f)
    assert.eq(written("/etc/openldap/tls/server.crt"), "PEM ldap1.crt")
    # the three empty branches
    assert.contains(mock.calls("cmd.ensure")[1].args["env"]["LDIF"], "dn: ou=services,dc=example,dc=org")

def test_login(ctx):
    installed()
    login(host("kc1", address = "10.0.0.2"), params_of(), lambda f: "PEM " + f)
    assert.contains(written("/etc/init.d/keycloak"), "--hostname=https://10.0.0.2:8443")
    login(host("kc1", address = "10.0.0.2"), params_of(keycloak_url = "https://id.example.org"), lambda f: "PEM " + f)
    assert.contains([c.args["data"] for c in mock.calls("file.content") if c.args["path"] == "/etc/init.d/keycloak"][1], "--hostname=https://id.example.org")
