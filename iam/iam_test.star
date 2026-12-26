"""Tests of iam/openldap.star and iam/keycloak.star against mocked operations.

sidera course test iam
"""

load("//iam/keycloak.star", "environment", "keycloak", "keycloak_settings")
load("//iam/openldap.star", "base_of", "directory", "ldap_settings", "tree")

def system(family, id = "", version = "1"):
    return {"returns": {"os": {"family": family, "id": id or family, "version": version, "name": (id or family) + " " + version, "kernel": "Linux", "release": "6", "arch": "x86_64", "hostname": "h"}}}

def installed(os = system("debian")):
    mock.op("facts.gather", answer = lambda c: os)
    mock.op("file.stat", returns = {"exists": False, "type": "absent"})
    for op in ["cmd.ensure", "cmd.query", "file.content", "file.directory", "file.download", "file.unpack", "file.absent", "pkg.package", "service.service", "service.restart", "user.group", "user.user"]:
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
    ensures = [c for c in mock.calls("cmd.ensure") if c.args["src"].startswith("iam/")]
    assert.eq([c.args["src"] for c in ensures], ["iam/scripts/preseed.sh", "iam/scripts/ldap-base.sh", "iam/scripts/ldap-add.sh"])
    assert.contains(ensures[1].args["env"]["BASE"], "dn: dc=example,dc=org\n")
    assert.eq(sorted(ensures[1].args["secret_env"].keys()), ["ADMIN"])
    assert.eq(sorted(ensures[2].args["secret_env"].keys()), ["LDIF"])
    paths = [c.args["path"] for c in mock.calls("file.content")]
    assert.eq(paths, ["/etc/ldap/tls/ca.crt", "/etc/ldap/tls/server.crt", "/etc/ldap/tls/server.key", "/etc/ldap/iam.conf", "/etc/systemd/system/iam-openldap.service"])
    # the package's own service is off
    assert.eq([(c.args["state"], c.args["enabled"]) for c in mock.calls("service.service") if c.args["name"] == "slapd"], [("stopped", False)])

def test_directory_on_each_family(ctx):
    want = {
        "redhat": (["epel-release", "openldap-servers", "openldap-clients"], "/etc/openldap/iam.conf", "/var/lib/ldap/iam", False),
        "alpine": (["openldap", "openldap-back-mdb", "openldap-clients"], "/etc/openldap/iam.conf", "/var/lib/openldap/iam", True),
    }
    for family in want:
        packages, path, data, module = want[family]
        installed(system(family))
        h = host(family)
        directory(h, ldap_settings(domain = "example.org", admin_password = secret("env:ADMIN"), ca = "CA", cert = "CERT", key = secret("env:KEY"), epel = True))
        assert.eq([c.args["name"] for c in mock.calls("pkg.package") if c.host == family], packages)
        conf = {c.args["path"]: c.args["data"] for c in mock.calls("file.content") if c.host == family}[path]
        assert.contains(conf, "directory %s\n" % data)
        assert.contains(conf, "include /etc/openldap/schema/inetorgperson.schema\n")
        assert.eq("moduleload back_mdb" in conf, module)

def test_epel_only_when_asked(ctx):
    installed(system("redhat"))
    directory(host("el"), ldap_settings(domain = "example.org", admin_password = secret("env:ADMIN"), ca = "CA", cert = "CERT", key = secret("env:KEY")))
    assert.eq([c.args["name"] for c in mock.calls("pkg.package")], ["openldap-servers", "openldap-clients"])

def test_directory_refuses_one_it_did_not_make(ctx):
    installed()
    mock.op("file.stat", returns = {"exists": True, "type": "file"})
    assert.fails(lambda: directory(host("ldap1"), ldap_settings(domain = "example.org", admin_password = secret("env:ADMIN"), ca = "CA", cert = "CERT", key = secret("env:KEY"))), "in /var/lib/ldap: export it with slapcat")
    assert.eq(mock.calls("pkg.package"), [])

def test_directory_without_secrets_in_its_tree(ctx):
    installed()
    directory(host("ldap1"), ldap_settings(domain = "example.org", admin_password = secret("env:ADMIN"), ca = "CA", cert = "CERT", key = secret("env:KEY"), tree = tree("dc=example,dc=org")))
    add = [c for c in mock.calls("cmd.ensure") if c.args["src"].startswith("iam/")][2]
    assert.contains(add.args["env"]["LDIF"], "dn: ou=people,dc=example,dc=org")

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
