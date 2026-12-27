"""Tests of iam/install.star against mocked operations: what it gives to each
module, and in which order.

sidera course test iam
"""

load("//iam/install.star", "MADE", "clients_of", "iam", "ldap", "login", "main", "some", "trusted", "url_of")
load("//iam/ops.star", "status", "uninstall", "upgrade")

def params_of(**kw):
    return struct(**dict(dict(
        tls = "pki", trust = "", secrets = "secrets", db_clients = [], domain = "example.org", epel = False, ldap_admin_password = secret("env:LDAP"), ldap_replicator_password = secret("env:LREPL"),
        keycloak_admin_password = secret("env:KC"), keycloak_version = "26.8.4", keycloak_sha256 = "f" * 64, keycloak_url = "", realm = "",
        realm_export = "", federation_password = secret("env:FED"), db_url = "", db_username = "keycloak", db_password = secret("env:DB"),
        postgres_password = secret("env:PG"), pg_replicator_password = secret("env:REPL"),
    ), **kw))

def installed():
    mock.op("facts.gather", returns = {"os": {"family": "alpine", "id": "alpine", "version": "3.23", "name": "alpine 3.23", "kernel": "Linux", "release": "6", "arch": "x86_64", "hostname": "h"}})
    mock.op("file.stat", returns = {"exists": False, "type": "absent"})
    mock.op("local.write")
    mock.op("local.ca", answer = lambda c: {"returns": {"certificate": "PEM " + c.args["name"] + "\n"}})
    mock.op("local.certificate", returns = {"certificate": "MADE"})
    seen = {}

    def password(c):
        new = c.args["dest"] not in seen
        seen[c.args["dest"]] = True
        return {"changed": new}

    mock.op("local.password", answer = password)
    for op in ["file.absent", "service.restart", "cmd.ensure", "file.content", "file.directory", "file.download", "file.unpack", "pkg.package", "service.service", "user.group", "user.user"]:
        mock.op(op)
    # the release of Keycloak, no other CA, and "1" for any other question
    said = {"keycloak/scripts/version.sh": "26.8.4\n", "certs/scripts/other.sh": ""}
    mock.op("cmd.query", answer = lambda c: {"returns": {"stdout": said.get(c.args.get("src"), "1\n")}})

def hosts(name, n, net):
    return [host("%s%d" % (name, i), address = "10.0.%d.%d" % (net, i)) for i in range(1, n + 1)]

pem = lambda f: "PEM " + f

def written(path, name):
    return [c.args["data"] for c in mock.calls("file.content") if c.args["path"] == path and c.host == name][0]

def test_ldap(ctx):
    installed()
    ldap(hosts("ldap", 1, 1), params_of(), pem)
    assert.eq(written("/etc/openldap/tls/server.crt", "ldap1"), "PEM ldap1.crt")
    # the three empty branches
    assert.contains(mock.calls("cmd.ensure")[-1].args["env"]["LDIF"], "dn: ou=services,dc=example,dc=org")

def test_login(ctx):
    installed()
    login(hosts("kc", 1, 2), [], params_of(), pem)
    assert.contains(written("/etc/init.d/keycloak", "kc1"), "--hostname=https://10.0.2.1:8443")
    login([host("other")], [], params_of(keycloak_url = "https://id.example.org"), pem)
    assert.contains(written("/etc/init.d/keycloak", "other"), "--hostname=https://id.example.org")

def test_clusters_and_their_wiring(ctx):
    installed()
    iam(hosts("ldap", 3, 1), hosts("kc", 2, 2), [], params_of(realm = "acme", keycloak_url = "https://id.example.org", db_url = "jdbc:postgresql://db/kc"), pem)
    assert.contains(written("/etc/init.d/keycloak", "kc2"), "--cache=ispn")
    wiring = mock.calls("cmd.ensure")[-2:]
    assert.eq([(c.host, c.args["src"]) for c in wiring], [("ldap1", "openldap/scripts/account.sh"), ("kc1", "keycloak/scripts/federation.sh")])
    assert.eq(wiring[0].args["args"], ["cn=keycloak,ou=services,dc=example,dc=org"])
    config = json.decode(wiring[1].args["env"]["CONFIG"])
    assert.eq(config["connectionUrl"], ["ldaps://10.0.1.1 ldaps://10.0.1.2 ldaps://10.0.1.3"])
    assert.eq((config["usersDn"], config["bindDn"]), (["ou=people,dc=example,dc=org"], ["cn=keycloak,ou=services,dc=example,dc=org"]))

def test_it_makes_the_certificates_and_the_passwords(ctx):
    installed()
    left_out = {k: secret(MADE) for k in ["ldap_admin_password", "ldap_replicator_password", "keycloak_admin_password", "federation_password", "db_password"]}
    iam(hosts("ldap", 1, 1), hosts("kc", 1, 2), [], params_of(tls = "", realm = "acme", **left_out), None)
    assert.eq(sorted({c.args["dest"]: True for c in mock.calls("local.password")}), ["secrets/iam-example.org/federation.password", "secrets/keycloak-keycloak/admin.password", "secrets/openldap-example.org/admin.password"])
    assert.eq(written("/etc/keycloak/tls.crt", "kc1"), "MADE")
    # Keycloak trusts the CA of the directory
    assert.eq(written("/etc/keycloak/ca.crt", "kc1"), "PEM openldap-example.org CA\n")

def test_what_keycloak_trusts(ctx):
    installed()
    mock.op("local.read", returns = {"content": "MORE\n"})
    lhs, dbs = hosts("ldap", 1, 1), hosts("db", 3, 3)
    assert.eq(trusted(lhs, dbs, params_of(tls = ""), None), "PEM openldap-example.org CA\nPEM patroni-pg CA\n")
    assert.eq(trusted([], [], params_of(tls = ""), None), "")
    assert.eq(trusted(lhs, dbs, params_of(trust = "db.crt"), pem), "MORE\nPEM ca.crt\n")

def test_the_courses_of_its_life(ctx):
    installed()
    lhs, khs = hosts("ldap", 1, 1), hosts("kc", 1, 2)
    assert.eq(status([], khs, [], "example.org"), {"keycloak": {"members": {"kc1": "serves"}}})
    assert.eq(upgrade([], khs, [], "example.org", "26.8.4"), {"keycloak": {"kc1": "26.8.4"}})
    assert.fails(lambda: uninstall(lhs, khs, [], "example.org", data = True, confirm = "example.com"), 'give confirm = "example.org"')
    assert.eq(mock.calls("file.absent") + mock.calls("pkg.package"), [])
    uninstall(lhs, khs, [], "example.org", data = True, confirm = "example.org")
    assert.contains([c.args["path"] for c in mock.calls("file.absent")], "/etc/keycloak")

def test_refusals(ctx):
    installed()
    one, two, db = hosts("ldap", 1, 1), hosts("kc", 2, 2), hosts("db", 3, 3)
    def refused(lhs, khs, dbs, want, **kw):
        assert.fails(lambda: iam(lhs, khs, dbs, params_of(**kw), pem), want)

    refused([], two[:1], [], "it needs both", realm = "acme")
    refused(one, two[:1], [], "a file is the realm_export", realm = "realms/acme.json")
    refused(one, two, [], "needs a PostgreSQL database", keycloak_url = "https://id")
    refused(one, two, db, "needs keycloak_url")
    refused(one, two, db, "give one of them", db_url = "jdbc:postgresql://db/kc")
    refused(one, two, [], "db_url needs db_password", keycloak_url = "https://id", db_url = "jdbc:postgresql://db/kc", db_password = secret(MADE))
    assert.eq(mock.calls("pkg.package"), [])

def test_a_selection_of_nothing(ctx):
    fake = struct(fleet = struct(select = lambda sel: []))
    assert.eq(some(fake, ""), [])
    assert.fails(lambda: some(fake, "host:nobody"), "selects no host")

def test_refuses_a_limit(ctx):
    assert.fails(lambda: main(struct(fleet = struct(limit = "host:a"))), "--limit would set up a member")

def test_who_reaches_the_database(ctx):
    assert.eq(clients_of(hosts("kc", 2, 2), ["192.0.2.1/32"]), ["10.0.2.1/32", "10.0.2.2/32", "192.0.2.1/32"])

def test_the_url_of_the_database(ctx):
    assert.eq(url_of(hosts("db", 3, 3)), "jdbc:postgresql://" + "10.0.3.1:5432,10.0.3.2:5432,10.0.3.3:5432" + "/keycloak?targetServerType=primary&sslmode=verify-full&sslrootcert=/etc/keycloak/ca.crt")
