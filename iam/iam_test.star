"""Tests of iam/openldap.star and iam/keycloak.star against mocked operations.

sidera course test iam
"""

load("//iam/keycloak.star", "environment", "keycloak", "keycloak_settings")
load("//iam/openldap.star", "base_of", "directory", "ldap_settings", "tree")

def installed():
    for op in ["cmd.ensure", "cmd.query", "file.content", "file.directory", "file.download", "file.unpack", "file.absent", "pkg.package", "service.service", "user.user"]:
        mock.op(op)

def test_base_of(ctx):
    assert.eq(base_of("example.org"), "dc=example,dc=org")
    assert.fails(lambda: base_of("example..org"), "invalid domain")
    assert.fails(lambda: base_of(""), "invalid domain")

def test_tree(ctx):
    t = tree("dc=x", people = {"bob": secret("env:BOB"), "alice": secret("env:ALICE")}, groups = {"admins": ["alice"]},
             services = {"app": secret("env:APP")}, mail_domain = "x.org")
    assert.eq(type(t), "secret")
    assert.eq(type(tree("dc=x")), "string")
    assert.contains(tree("dc=x"), "dn: ou=services,dc=x\n")
    assert.fails(lambda: tree("dc=x", groups = {"g": ["nobody"]}), "no person nobody")
    assert.fails(lambda: tree("dc=x", groups = {"g": []}), "has no members")

def test_directory(ctx):
    installed()
    h = host("ldap1")
    directory(h, ldap_settings(domain = "example.org", admin_password = secret("env:ADMIN"), ca = "CA", cert = "CERT", key = secret("env:KEY"),
                               tree = tree("dc=example,dc=org", people = {"alice": secret("env:ALICE")})))
    ensures = mock.calls("cmd.ensure")
    assert.eq([c.args["src"] for c in ensures], ["iam/scripts/slapd.sh", "iam/scripts/ldap-tls.sh", "iam/scripts/ldap-add.sh"])
    assert.eq(ensures[0].args["args"], ["example.org", "example.org"])
    assert.eq(ensures[2].args["args"], ["dc=example,dc=org"])
    assert.eq(sorted(ensures[2].args["secret_env"].keys()), ["ADMIN", "LDIF"])
    paths = [c.args["path"] for c in mock.calls("file.content")]
    assert.eq(paths, ["/etc/ldap/tls/ca.crt", "/etc/ldap/tls/server.crt", "/etc/ldap/tls/server.key"])

def test_directory_without_secrets_in_its_tree(ctx):
    installed()
    directory(host("ldap1"), ldap_settings(domain = "example.org", admin_password = secret("env:ADMIN"), ca = "CA", cert = "CERT", key = secret("env:KEY"), tree = tree("dc=example,dc=org")))
    add = mock.calls("cmd.ensure")[2]
    assert.contains(add.args["env"]["LDIF"], "dn: ou=people,dc=example,dc=org")

def kc(**kw):
    return keycloak_settings(version = "26.8.2", sha256 = "f" * 64, admin_password = secret("env:KC"), cert = "CERT", key = secret("env:KEY"),
                             hostname = "https://id.example.org", **kw)

def test_keycloak(ctx):
    installed()
    keycloak(host("kc1"), kc(ca = "CA", realms = {"acme": "{}"}))
    assert.eq(mock.calls("file.download")[0].args["url"], "https://github.com/keycloak/keycloak/releases/download/26.8.2/keycloak-26.8.2.tar.gz")
    contents = {c.args["path"]: c.args for c in mock.calls("file.content")}
    unit = contents["/etc/systemd/system/keycloak.service"]["data"]
    assert.contains(unit, "--hostname=https://id.example.org ")
    assert.contains(unit, "--truststore-paths=/etc/keycloak/ca.crt")
    assert.eq(contents["/opt/keycloak/data/import/acme.json"]["data"], "{}")
    assert.eq(mock.calls("file.absent"), [])  # no reimport unless asked

def test_keycloak_reimports_only_when_asked(ctx):
    installed()
    mock.op("file.content", changed = True)
    keycloak(host("kc1"), kc(reimport = True))
    assert.eq(mock.calls("file.absent")[0].args["path"], "/opt/keycloak/data/h2")
    unit = [c.args["data"] for c in mock.calls("file.content") if c.args["path"].endswith(".service")][0]
    assert.true("truststore" not in unit)

def test_keycloak_settings(ctx):
    assert.fails(lambda: kc(db_url = "postgres://x"), "want jdbc:postgresql://")
    assert.fails(lambda: kc(db_url = "jdbc:postgresql://db/kc", reimport = True), "embedded database only")
    assert.fails(lambda: environment(kc(db_url = "jdbc:postgresql://db/kc")), "without db_password")
    assert.eq(type(environment(kc(db_url = "jdbc:postgresql://db/kc", db_username = "kc", db_password = secret("env:DB")))), "secret")
