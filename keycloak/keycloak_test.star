"""Tests of keycloak/keycloak.star against mocked operations.

sidera course test keycloak
"""

load("//keycloak/keycloak.star", "environment", "keycloak", "keycloak_settings")

def system(family, id = "", version = "1"):
    return {"returns": {"os": {"family": family, "id": id or family, "version": version, "name": (id or family) + " " + version, "kernel": "Linux", "release": "6", "arch": "x86_64", "hostname": "h"}}}

def installed(os = system("debian")):
    mock.op("facts.gather", answer = lambda c: os)
    mock.op("file.stat", returns = {"exists": False, "type": "absent"})
    for op in ["cmd.ensure", "cmd.query", "file.content", "file.directory", "file.download", "file.unpack", "file.absent", "pkg.package", "service.service", "service.restart", "user.group", "user.user"]:
        mock.op(op)

def kc(**kw):
    return keycloak_settings(version = "26.8.4", sha256 = "f" * 64, admin_password = secret("env:KC"), cert = "CERT", key = secret("env:KEY"),
                             hostname = "https://id.example.org", **kw)

def test_keycloak(ctx):
    installed()
    keycloak(host("kc1"), kc(ca = "CA", realms = {"acme": "{}"}))
    assert.eq(mock.calls("file.download")[0].args["url"], "https://github.com/keycloak/keycloak/releases/download/26.8.4/keycloak-26.8.4.tar.gz")
    contents = {c.args["path"]: c.args for c in mock.calls("file.content")}
    unit = contents["/etc/systemd/system/keycloak.service"]["data"]
    assert.contains(unit, "--hostname=https://id.example.org ")
    assert.contains(unit, "--truststore-paths=/etc/keycloak/ca.crt")
    assert.eq(contents["/opt/keycloak/data/import/acme.json"]["data"], "{}")
    assert.eq(mock.calls("file.absent"), [])  # no reimport unless asked

def test_keycloak_on_each_family(ctx):
    for family, java in [("debian", "openjdk-21-jre-headless"), ("redhat", "java-21-openjdk-headless"), ("alpine", "openjdk21-jre-headless")]:
        installed(system(family))
        keycloak(host(family), kc())
        assert.eq([c.args["name"] for c in mock.calls("pkg.package") if c.host == family], [java, "curl", "tar"])
    script = [c.args["data"] for c in mock.calls("file.content") if c.args["path"] == "/etc/init.d/keycloak"][0]
    assert.contains(script, "export JAVA_OPTS_KC_HEAP=-Xmx768m\n")
    installed(system("debian", version = "12"))
    assert.fails(lambda: keycloak(host("kc"), kc()), "Debian 12, which has no Java 21")

def test_keycloak_reimports_only_when_asked(ctx):
    installed()
    mock.op("file.content", changed = True)
    keycloak(host("kc1"), kc(reimport = True))
    assert.eq(mock.calls("file.absent")[0].args["path"], "/opt/keycloak/data/h2")
    unit = [c.args["data"] for c in mock.calls("file.content") if c.args["path"].endswith(".service")][0]
    assert.true("truststore" not in unit)

def test_keycloak_restarts_for_a_new_realm(ctx):
    installed()
    mock.op("file.content", answer = lambda c: {"changed": c.args["path"].endswith("/acme.json")})
    keycloak(host("kc1"), kc(realms = {"acme": "{}"}))
    assert.eq(len(mock.calls("service.restart")), 1)

def test_keycloak_settings(ctx):
    assert.fails(lambda: kc(db_url = "postgres://x"), "want jdbc:postgresql://")
    assert.fails(lambda: kc(db_url = "jdbc:postgresql://db/kc", reimport = True), "embedded database only")
    assert.fails(lambda: environment(kc(db_url = "jdbc:postgresql://db/kc")), "without db_password")
    assert.eq(type(environment(kc(db_url = "jdbc:postgresql://db/kc", db_username = "kc", db_password = secret("env:DB")))), "secret")
