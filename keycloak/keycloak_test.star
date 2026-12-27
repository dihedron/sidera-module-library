"""Tests of keycloak/keycloak.star against mocked operations.

sidera course test keycloak
"""

load("//keycloak/install.star", "main")
load("//keycloak/keycloak.star", "agreed", "environment", "federation", "keycloak", "keycloak_settings", "known_hash", "names_of")

def system(family, id = "", version = "1"):
    return {"returns": {"os": {"family": family, "id": id or family, "version": version, "name": (id or family) + " " + version, "kernel": "Linux", "release": "6", "arch": "x86_64", "hostname": "h"}}}

def installed(os = system("debian"), have = {}, there = [], simulated = False):
    """Hosts with the releases in have, and the files in there. One without a release
    has what is unpacked on it, but for a simulation."""
    now = dict(have)

    def query(c):
        src = c.args.get("src")
        if src == "keycloak/scripts/version.sh":
            return {"returns": {"stdout": now.get(c.host, "")}}
        return {"returns": {"stdout": "PUBLIC" if src == "certs/scripts/public.sh" else ""}}

    def unpack(c):
        if not simulated:
            now[c.host] = now.get(c.host) or "26.8.4"
        return {"changed": True}

    mock.op("facts.gather", answer = lambda c: os)
    mock.op("file.stat", answer = lambda c: {"returns": {"exists": c.args["path"] in there, "type": "file"}})
    mock.op("cmd.query", answer = query)
    mock.op("file.unpack", answer = unpack)
    mock.op("local.write")
    mock.op("local.ca", returns = {"certificate": "CA PEM"})
    mock.op("local.certificate", returns = {"certificate": "MADE"})
    mock.op("local.password", answer = lambda c: {"changed": simulated or len(mock.calls("local.password")) == 1})
    for op in ["cmd.ensure", "file.content", "file.directory", "file.download", "file.absent", "pkg.package", "service.service", "service.restart", "user.group", "user.user"]:
        mock.op(op)

DB = dict(db_url = "jdbc:postgresql://db/kc", db_username = "kc", db_password = secret("env:DB"))

def kc(*names, **kw):
    names = names or ["kc1"]
    return keycloak_settings(version = "26.8.4", sha256 = "f" * 64, admin_password = secret("env:KC"),
                             certs = {n: "CERT " + n for n in names}, keys = {n: secret("env:KEY") for n in names},
                             hostname = "https://id.example.org", **kw)

def test_keycloak(ctx):
    installed()
    keycloak([host("kc1")], kc(ca = "CA", realms = {"acme": "{}"}))
    assert.eq(mock.calls("file.download")[0].args["url"], "https://github.com/keycloak/keycloak/releases/download/26.8.4/keycloak-26.8.4.tar.gz")
    contents = {c.args["path"]: c.args for c in mock.calls("file.content")}
    unit = contents["/etc/systemd/system/keycloak.service"]["data"]
    assert.contains(unit, "--hostname=https://id.example.org ")
    assert.contains(unit, "--cache=local")
    assert.contains(unit, "--truststore-paths=/etc/keycloak/ca.crt")
    assert.eq(contents["/opt/keycloak/data/import/acme.json"]["data"], "{}")
    assert.eq(mock.calls("file.absent"), [])  # no reimport unless asked

def test_keycloak_on_each_family(ctx):
    for family, java in [("debian", "openjdk-21-jre-headless"), ("redhat", "java-21-openjdk-headless"), ("alpine", "openjdk21-jre-headless")]:
        installed(system(family))
        keycloak([host(family)], kc(family))
        assert.eq([c.args["name"] for c in mock.calls("pkg.package") if c.host == family], [java, "curl", "tar"])
    script = [c.args["data"] for c in mock.calls("file.content") if c.args["path"] == "/etc/init.d/keycloak"][0]
    assert.contains(script, "export JAVA_OPTS_KC_HEAP=-Xmx768m\n")
    installed(system("debian", version = "12"))
    assert.fails(lambda: keycloak([host("kc1")], kc()), "Debian 12, which has no Java 21")

def test_keycloak_reimports_only_when_asked(ctx):
    installed()
    mock.op("file.content", changed = True)
    keycloak([host("kc1")], kc(reimport = True))
    assert.eq(mock.calls("file.absent")[0].args["path"], "/opt/keycloak/data/h2")
    unit = [c.args["data"] for c in mock.calls("file.content") if c.args["path"].endswith(".service")][0]
    assert.true("truststore" not in unit)

def test_keycloak_restarts_for_a_new_realm(ctx):
    installed()
    mock.op("file.content", answer = lambda c: {"changed": c.args["path"].endswith("/acme.json")})
    keycloak([host("kc1")], kc(realms = {"acme": "{}"}))
    assert.eq(len(mock.calls("service.restart")), 1)

def test_its_own_certificates_and_password(ctx):
    installed()
    s = keycloak([host("kc1", address = "10.0.0.1")], keycloak_settings("https://id.example.org:8443", name = "shop"))
    assert.eq(s.admin_password.ref, "file:secrets/keycloak-shop/admin.password")
    asked = mock.calls("local.certificate")[0].args
    assert.eq((asked["dest"], asked["names"], asked["addresses"]), ("secrets/keycloak-shop/kc1.crt", ["id.example.org"], ["10.0.0.1"]))
    files = {c.args["path"]: c.args for c in mock.calls("file.content")}
    assert.eq((files["/etc/keycloak/tls.crt"]["data"], files["/etc/keycloak/tls-ca.crt"]["data"]), ("MADE", "CA PEM"))
    assert.true("/etc/keycloak/tls.key" not in files)
    guards = [(c.args["src"], c.args["args"]) for c in mock.calls("cmd.ensure") if c.args.get("secret_env")]
    assert.eq(guards, [("keycloak/scripts/password.sh", ["/etc/keycloak/keycloak.env"])])

def test_certificates_that_were_given_are_not_replaced(ctx):
    installed(have = {"kc1": "26.8.4"}, there = ["/etc/keycloak/tls.crt"])
    assert.fails(lambda: keycloak([host("kc1")], keycloak_settings("https://id")), "kc1 has a certificate that was given")

def test_names_of(ctx):
    assert.eq(names_of("https://id.example.org"), (["id.example.org"], []))
    assert.eq(names_of("https://id.example.org:8443/auth"), (["id.example.org"], []))
    assert.eq(names_of("https://10.0.0.1:8443"), ([], ["10.0.0.1"]))
    assert.eq(names_of("https://[2001:db8::1]:8443"), ([], ["2001:db8::1"]))

def test_a_simulation_of_a_new_one(ctx):
    installed(simulated = True)
    s = keycloak([host("kc1")], keycloak_settings("https://id"))
    assert.eq(s, None)
    assert.eq(mock.calls("service.service"), [])
    federation([host("kc1")], s, "acme", ["ldaps://a"], "ou=people,dc=x", "cn=kc,dc=x", secret("env:BIND"))

def test_releases(ctx):
    hosts = [host("kc1"), host("kc2")]
    installed(have = {"kc1": "26.8.4", "kc2": "26.8.4"})
    assert.fails(lambda: agreed(hosts, "26.8.3"), "26.8.3 is older than what is installed")
    agreed(hosts, "26.8.4")
    agreed(hosts, "26.9.0")  # they keep theirs
    installed(have = {"kc1": "26.8.3"})
    assert.fails(lambda: agreed(hosts, "26.8.4"), "a new member needs the release of the others")
    agreed(hosts, "26.8.3")
    installed(there = ["/opt/keycloak.old"])
    assert.fails(lambda: agreed(hosts, "26.8.4"), "an upgrade broke off on kc1")
    assert.fails(lambda: known_hash("1.0.0"), "give its sha256")

def test_another_release_stays(ctx):
    installed(have = {"kc1": "26.8.3"})
    keycloak([host("kc1")], kc())
    assert.eq(mock.calls("file.download") + mock.calls("file.unpack"), [])

def test_keycloak_settings(ctx):
    assert.fails(lambda: kc(db_url = "postgres://x"), "want jdbc:postgresql://")
    assert.fails(lambda: kc(db_url = "jdbc:postgresql://db/kc", reimport = True), "embedded database only")
    assert.fails(lambda: environment(kc(db_url = "jdbc:postgresql://db/kc")), "without db_password")
    assert.eq(type(environment(kc(**DB))), "secret")

def test_cluster(ctx):
    installed()
    hosts = [host("kc%d" % i, address = "10.0.0.%d" % i) for i in [1, 2]]
    keycloak(hosts, kc("kc1", "kc2", **DB))
    units = {c.host: c.args["data"] for c in mock.calls("file.content") if c.args["path"].endswith("/keycloak.service")}
    for h in hosts:
        assert.contains(units[h.name], "--cache=ispn --cache-stack=jdbc-ping --cache-embedded-mtls-enabled=true --cache-embedded-network-bind-address=%s" % h.address)
    reached = [(c.host, c.args["args"]) for c in mock.calls("cmd.query") if c.args.get("src") == "keycloak/scripts/reaches.sh"]
    assert.eq(reached, [(h, [a, port]) for h, a in [("kc1", "10.0.0.2"), ("kc2", "10.0.0.1")] for port in ["7800", "57800"]])
    assert.fails(lambda: keycloak(hosts, kc("kc1", "kc2")), "a cluster needs a PostgreSQL database")
    assert.fails(lambda: keycloak(hosts, kc("kc1", **DB)), "no certificate or key for kc2")
    assert.fails(lambda: keycloak([], kc()), "no hosts")

def test_federation(ctx):
    installed()
    f = lambda urls: federation([host("kc1"), host("kc2")], kc(), "acme", urls, "ou=people,dc=x", "cn=kc,dc=x", secret("env:BIND"))
    f(["ldaps://a", "ldaps://b"])
    calls = mock.calls("cmd.ensure")
    assert.eq([(c.host, c.args["args"]) for c in calls], [("kc1", ["https://127.0.0.1:8443", "acme", "ldap"])])
    config = json.decode(calls[0].args["env"]["CONFIG"])
    assert.eq((config["connectionUrl"], config["editMode"]), (["ldaps://a ldaps://b"], ["READ_ONLY"]))
    assert.eq(sorted(calls[0].args["secret_env"].keys()), ["ADMIN", "BIND"])
    assert.fails(lambda: f(["ldap://a"]), "want ldaps://")
    assert.fails(lambda: federation([host("kc1")], keycloak_settings("https://id"), "acme", ["ldaps://a"], "u", "b", secret("env:BIND")), "give the settings that keycloak() returned")

def test_refuses_a_limit(ctx):
    assert.fails(lambda: main(struct(fleet = struct(limit = "host:a"))), "--limit would set up a member")

def test_keycloak_on_the_bsds(ctx):
    def bsd(family, kernel):
        return {"returns": {"os": {"family": family, "id": family, "version": "15.2", "name": family, "kernel": kernel, "release": "15.2", "arch": "amd64", "hostname": "h"}}}

    installed(bsd("freebsd", "FreeBSD"))
    keycloak([host("f")], kc("f"))
    assert.eq([c.args["name"] for c in mock.calls("pkg.package")], ["openjdk21-jre", "curl"])
    installed(bsd("openbsd", "OpenBSD"))
    assert.fails(lambda: keycloak([host("o")], kc("o")), "o has no X11 libraries")
    installed(bsd("openbsd", "OpenBSD"), there = ["/usr/X11R6/lib"])
    keycloak([host("o")], kc("o"))
    files = {c.args["path"]: c.args for c in mock.calls("file.content") if c.host == "o"}
    assert.contains(files["/etc/rc.d/keycloak"]["data"], "export JAVA=/usr/local/jdk-21/bin/java;")
    assert.contains(files["/etc/rc.d/keycloak"]["data"], "pexp='(/bin/sh /opt/keycloak/bin/kc.sh|/usr/local/jdk-21/bin/java) .*'")
    assert.eq((files["/etc/keycloak/keycloak.env"]["mode"], files["/etc/keycloak/keycloak.env"]["group"]), ("0640", "keycloak"))
