"""Tests of openldap/openldap.star against mocked operations.

sidera course test openldap
"""

load("//openldap/openldap.star", "account", "base_of", "directory", "in_sync", "ldap_settings", "tree")
load("//openldap/install.star", "main")

def system(family, id = "", version = "1"):
    return {"returns": {"os": {"family": family, "id": id or family, "version": version, "name": (id or family) + " " + version, "kernel": "Linux", "release": "6", "arch": "x86_64", "hostname": "h"}}}

def bsd(family):
    return {"returns": {"os": {"family": family, "id": family, "version": "15.2", "name": family, "kernel": {"freebsd": "FreeBSD", "openbsd": "OpenBSD"}[family], "release": "15.2", "arch": "amd64", "hostname": "h"}}}

def answers_of(c, ids = {}, states = {}, version = "2.6.10", other = []):
    """What a script prints on a host: by ids the ID of its base entry, by states the
    changes it holds; those in other trust another CA than the project's."""
    src = c.args.get("src")
    if src == "certs/scripts/other.sh":
        return "other" if c.host in other else ""
    return {
        "openldap/scripts/version.sh": version,
        "openldap/scripts/base-id.sh": ids.get(c.host, ""),
        "openldap/scripts/state.sh": states.get(c.host, "1\n"),
        "certs/scripts/public.sh": "PUBLIC " + c.host,
    }.get(src, "")

def installed(os = system("debian")):
    mock.op("facts.gather", answer = lambda c: os)
    mock.op("file.stat", returns = {"exists": False, "type": "absent"})
    mock.op("cmd.query", answer = lambda c: {"returns": {"stdout": answers_of(c)}})
    for op in ["cmd.ensure", "file.content", "file.directory", "file.download", "file.unpack", "file.absent", "pkg.package", "service.service", "service.restart", "user.group", "user.user"]:
        mock.op(op)

def config(*names, **kw):
    return ldap_settings(domain = "example.org", admin_password = secret("env:ADMIN"), ca = "CA", certs = {n: "CERT " + n for n in names},
                         keys = {n: secret("env:KEY") for n in names}, **kw)

def three():
    return [host("ldap%d" % i, address = "10.0.0.%d" % i) for i in [1, 2, 3]]

# answers of cmd.query: the base entry's id and the state of each host
def replicas(ids = {}, states = {}, **more):
    mock.op("file.stat", answer = lambda c: {"returns": {"exists": c.host in ids and c.args["path"].endswith("/iam/data.mdb"), "type": "file"}})
    mock.op("cmd.query", answer = lambda c: {"returns": {"stdout": answers_of(c, ids, states, **more), "exit_code": 0}})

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
    directory([h], config("ldap1", tree = tree("dc=example,dc=org", people = {"alice": secret("env:ALICE")})))
    ensures = mock.calls("cmd.ensure")
    assert.eq([c.args["src"] for c in ensures], ["openldap/scripts/preseed.sh", "openldap/scripts/ldap-add.sh", "openldap/scripts/account.sh", "openldap/scripts/ldap-add.sh"])
    assert.contains(ensures[1].args["env"]["LDIF"], "dn: dc=example,dc=org\n")
    assert.eq(ensures[2].args["args"], ["cn=admin,dc=example,dc=org"])
    assert.eq(sorted(ensures[2].args["secret_env"].keys()), ["PW"])
    assert.eq(sorted(ensures[3].args["secret_env"].keys()), ["LDIF"])
    paths = [c.args["path"] for c in mock.calls("file.content")]
    assert.eq(paths, ["/etc/ldap/tls/ca.crt", "/etc/ldap/tls/server.crt", "/etc/ldap/tls/server.key", "/etc/ldap/iam.conf", "/etc/systemd/system/iam-openldap.service"])
    # the package's own service is off
    assert.eq([(c.args["state"], c.args["enabled"]) for c in mock.calls("service.service") if c.args["name"] == "slapd"], [("stopped", False)])

def test_directory_on_each_family(ctx):
    want = {
        "redhat": (["epel-release", "openldap-servers", "openldap-clients"], "/etc/openldap/iam.conf", "/var/lib/ldap/iam", False),
        "alpine": (["openldap", "openldap-back-mdb", "openldap-overlay-syncprov", "openldap-clients"], "/etc/openldap/iam.conf", "/var/lib/openldap/iam", True),
    }
    for family in want:
        packages, path, data, module = want[family]
        installed(system(family))
        h = host(family)
        directory([h], config(family, epel = True))
        assert.eq([c.args["name"] for c in mock.calls("pkg.package") if c.host == family], packages)
        conf = {c.args["path"]: c.args["data"] for c in mock.calls("file.content") if c.host == family}[path]
        assert.contains(conf, "directory %s\n" % data)
        assert.contains(conf, "include /etc/openldap/schema/inetorgperson.schema\n")
        assert.eq("moduleload back_mdb" in conf, module)
        assert.true("syncrepl" not in conf and "syncprov" not in conf)

def test_epel_only_when_asked(ctx):
    installed(system("redhat"))
    directory([host("el")], config("el"))
    assert.eq([c.args["name"] for c in mock.calls("pkg.package")], ["openldap-servers", "openldap-clients"])

def test_directory_refuses_one_it_did_not_make(ctx):
    installed()
    mock.op("file.stat", returns = {"exists": True, "type": "file"})
    assert.fails(lambda: directory([host("ldap1")], config("ldap1")), "in /var/lib/ldap: export it with slapcat")
    assert.eq(mock.calls("pkg.package"), [])

def test_directory_without_secrets_in_its_tree(ctx):
    installed()
    directory([host("ldap1")], config("ldap1", tree = tree("dc=example,dc=org")))
    add = mock.calls("cmd.ensure")[3]
    assert.contains(add.args["env"]["LDIF"], "dn: ou=people,dc=example,dc=org")

def test_directory_of_three(ctx):
    installed()
    replicas()
    directory(three(), config("ldap1", "ldap2", "ldap3", replicator_password = secret("env:REPL")))
    confs = {c.host: c.args for c in mock.calls("file.content") if c.args["path"] == "/etc/ldap/iam.conf"}
    # it holds the replicator's password
    assert.eq([(h, type(confs[h]["secret_data"]), confs[h].get("data")) for h in sorted(confs)], [("ldap%d" % i, "secret", None) for i in [1, 2, 3]])
    # the entries are made once, on the first host
    accounts = [(c.host, c.args["args"][0]) for c in mock.calls("cmd.ensure") if c.args["src"].endswith("/account.sh")]
    assert.eq(accounts, [("ldap1", "cn=admin,dc=example,dc=org"), ("ldap1", "cn=replicator,dc=example,dc=org")])

def test_directory_grows_from_the_host_that_has_it(ctx):
    installed()
    replicas(ids = {"ldap2": "u-2\n"})
    directory(three(), config("ldap1", "ldap2", "ldap3", replicator_password = secret("env:REPL")))
    assert.eq({c.host: True for c in mock.calls("cmd.ensure") if not c.args["src"].endswith("/preseed.sh")}, {"ldap2": True})

def test_directory_refusals(ctx):
    installed()
    replicas(ids = {"ldap1": "u-1\n", "ldap2": "u-2\n"})
    full = config("ldap1", "ldap2", "ldap3", replicator_password = secret("env:REPL"))
    assert.fails(lambda: directory(three(), full), "ldap1, ldap2 have directories made apart")
    assert.fails(lambda: directory(three(), config("ldap1")), "no certificate or key for ldap2")
    assert.fails(lambda: directory([], full), "0 hosts")
    assert.fails(lambda: directory(three() + [host("ldap4")], full), "4 hosts")
    assert.eq(mock.calls("pkg.package"), [])

def own(changed = False):
    mock.op("local.ca", returns = {"certificate": "OWN CA"})
    mock.op("local.write")
    mock.op("local.password", changed = changed)
    mock.op("local.certificate", answer = lambda c: {"returns": {"certificate": "OWN " + c.args["name"]}})

def test_own_certificates_and_passwords(ctx):
    installed()
    replicas()
    own()
    directory(three(), ldap_settings("example.org"))
    files = {(c.host, c.args["path"]): c.args for c in mock.calls("file.content")}
    assert.eq(files[("ldap2", "/etc/ldap/tls/server.crt")]["data"], "OWN ldap2")
    assert.eq(files[("ldap2", "/etc/ldap/tls/ca.crt")]["data"], "OWN CA")
    assert.true(("ldap2", "/etc/ldap/tls/server.key") not in files)
    ensures = [c for c in mock.calls("cmd.ensure") if c.host == "ldap1"]
    assert.eq([c.args["args"] for c in ensures if c.args["src"] == "certs/scripts/key.sh"], [["/etc/ldap/tls/server.key", "root", "openldap", "0640"]])
    # the passwords are those of the files, and are tried before anything changes
    assert.eq([(c.args["src"].split("/")[-1], c.args["args"][0].split(",")[0], c.args["secret_env"]["PW"].ref) for c in ensures if "PW" in (c.args["secret_env"] or {})], [
        (script, "cn=" + who, "file:secrets/openldap-example.org/%s.password" % who)
        for script in ["password.sh", "account.sh"]
        for who in ["admin", "replicator"]
    ])

def test_one_host_needs_no_replicator(ctx):
    installed()
    replicas()
    own()
    directory([host("ldap1", address = "10.0.0.1")], ldap_settings("example.org"))
    assert.eq([c.args["dest"] for c in mock.calls("local.password")], ["secrets/openldap-example.org/admin.password"])

def test_lost_secrets(ctx):
    installed()
    replicas(ids = {"ldap1": "u-1\n"}, other = ["ldap1"])
    own()
    assert.fails(lambda: directory(three(), ldap_settings("example.org")), "ldap1: another CA")
    assert.eq(mock.calls("file.content") + mock.calls("local.password"), [])

def test_a_simulation_of_a_new_directory(ctx):
    installed()
    replicas(version = "")
    own(changed = True)
    directory(three(), ldap_settings("example.org"))
    assert.eq(mock.calls("file.content"), [])

def test_data_that_an_uninstall_left(ctx):
    # the server comes back first, as it reads whose data it is
    installed()
    replicas(ids = {"ldap2": "u-2\n"}, version = "")
    own()
    directory(three(), ldap_settings("example.org"))
    assert.eq(mock.calls("pkg.package")[0].host, "ldap2")

def test_in_sync(ctx):
    replicas(states = {"ldap1": "a\nb\n", "ldap2": "a\nb\n", "ldap3": "a\n"})
    in_sync(three()[:2], "dc=x")
    assert.fails(lambda: in_sync(three(), "dc=x"), "the hosts differ")
    # a host with nothing yet is not one that agrees
    replicas(states = {"ldap1": "", "ldap2": "", "ldap3": ""})
    assert.fails(lambda: in_sync(three(), "dc=x"), "the hosts differ")

def test_account(ctx):
    installed()
    account(three(), "cn=app,ou=services,dc=x", secret("env:APP"))
    assert.eq([(c.host, c.args["args"]) for c in mock.calls("cmd.ensure")], [("ldap1", ["cn=app,ou=services,dc=x"])])

def test_refuses_a_limit(ctx):
    assert.fails(lambda: main(struct(fleet = struct(limit = "host:a"))), "--limit would set up a member")

def test_directory_on_the_bsds(ctx):
    want = {
        "freebsd": ("openldap26-server", "/usr/local/etc/openldap/iam.conf", "/var/db/openldap-data/iam", "/usr/local/etc/rc.d/iam_openldap"),
        "openbsd": ("openldap-server--", "/etc/openldap/iam.conf", "/var/openldap-data/iam", "/etc/rc.d/iam_openldap"),
    }
    for family, (package, path, data, rc) in want.items():
        installed(bsd(family))
        replicas()
        directory([host(family, address = "10.0.1.1"), host("o" + family, address = "10.0.1.2")], config(family, "o" + family, replicator_password = secret("env:REPL")))
        assert.eq([c.args["name"] for c in mock.calls("pkg.package") if c.host == family], [package])
        files = {c.args["path"]: c.args for c in mock.calls("file.content") if c.host == family}
        assert.true(path in files, path)
        assert.contains(files[rc]["data"], "/usr/local/libexec/slapd")
        assert.true(data in [c.args["path"] for c in mock.calls("file.directory") if c.host == family], data)
