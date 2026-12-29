"""Tests of patroni/cluster.star against mocked operations.

sidera course test patroni
"""

load("//patroni/cluster.star", "PGDG_FINGERPRINT", "PGDG_YUM_KEYS", "cluster", "database", "ready", "settings", "sorting")

SUMS = """aaaa  etcd-v3.6.18-darwin-arm64.zip
%s  etcd-v3.6.18-linux-amd64.tar.gz
%s  etcd-v3.6.18-linux-arm64.tar.gz
""" % ("f" * 64, "e" * 64)

def system(family, id, version, arch = "x86_64"):
    return {"returns": {"os": {"family": family, "id": id, "version": version, "name": id + " " + version, "kernel": "Linux", "release": "6", "arch": arch, "hostname": "h"}}}

UBUNTU = system("debian", "ubuntu", "24.04")
MIXED = {"db1": UBUNTU, "db2": system("debian", "debian", "12"), "db3": system("redhat", "rocky", "9.7", arch = "aarch64")}

def members_json(states):
    return json.encode([{"Member": n, "Role": r, "State": st} for n, r, st in states])

READY = members_json([("db1", "Leader", "running"), ("db2", "Quorum Standby", "streaming"), ("db3", "Quorum Standby", "streaming")])

def nodes(n = 3):
    return [host("db%d" % i, address = "10.0.0.%d" % i) for i in range(1, n + 1)]

def config(hosts, **kw):
    return settings(
        ca = "CA PEM",
        certs = {h.name: "CERT " + h.name for h in hosts},
        keys = {h.name: secret("env:KEY_" + h.name) for h in hosts},
        postgres_password = secret("env:PG"),
        replicator_password = secret("env:REPL"),
        **kw
    )

def query(fingerprint, patronictl, unsafe, paused):
    def answer(c):
        s = c.args.get("script") or c.args["src"]
        if s == "patroni/scripts/sorting.sh":
            return {"returns": {"stdout": unsafe, "exit_code": 2 if unsafe == "down" else 0}}
        if s == "patroni/scripts/paused.sh":
            # paused by an earlier run, or by this one
            done = paused or [p for p in mock.calls("cmd.sh") if "pause" in p.args["args"]]
            return {"returns": {"stdout": "", "exit_code": 0 if done else 1}}
        if "pg_is_in_recovery" in s:
            return {"returns": {"stdout": "f\n" if c.host == "db2" else "t\n"}}
        if s == "patroni/scripts/fingerprints.sh":
            yum = PGDG_YUM_KEYS["arm64" if c.host in MIXED and MIXED[c.host]["returns"]["os"]["arch"] == "aarch64" else "amd64"][1]
            return {"returns": {"stdout": (fingerprint or (yum if "RPM-GPG" in c.args["args"][0] else PGDG_FINGERPRINT)) + "\n"}}
        if s == "etcd/scripts/installed.sh":
            return {"returns": {"stdout": "3.6.18" if [p for p in mock.calls("pkg.package") if p.args["name"] == "tar"] else ""}}
        if "os-release" in s:
            return {"returns": {"stdout": "noble\n"}}
        if "patronictl" in s:
            return {"returns": {"stdout": patronictl}}
        return {"returns": {"stdout": ""}}
    return answer

def installed(fingerprint = "", patronictl = READY, systems = {}, made = False, unsafe = "", plain = False, paused = False, removed = False):
    mock.op("facts.gather", answer = lambda c: systems.get(c.host, UBUNTU))
    def there(path):
        if path.endswith(".yml"):
            return [c for c in mock.calls("file.content") if c.args["path"] == path] != []
        return plain if path.endswith("/patroni-etcd.service") else made and not (removed and path.endswith("/patroni.service"))

    mock.op("file.stat", answer = lambda c: {"returns": {"exists": there(c.args["path"])}})
    mock.op("http.get", answer = lambda c: {"returns": {"body": SUMS if c.args["url"].endswith("SHA256SUMS") else "KEY of " + c.args["url"]}})
    mock.op("cmd.query", answer = query(fingerprint, patronictl, unsafe, paused))
    for op in ["cmd.ensure", "cmd.sh", "file.absent", "file.content", "file.download", "file.unpack", "file.line", "file.link", "file.directory", "pkg.package", "service.reload", "service.restart", "service.service", "user.group", "user.user"]:
        mock.op(op)

def packages(name):
    return [c.args["name"] for c in mock.calls("pkg.package") if c.host == name]

def test_mixed_cluster(ctx):
    installed(systems = MIXED)
    hosts = nodes()
    cluster(hosts, config(hosts))
    assert.eq({c.host: c.args["sha256"][0] for c in mock.calls("file.download")}, {"db1": "f", "db2": "f", "db3": "e"})
    assert.eq(packages("db2"), ["postgresql-common", "postgresql-17", "patroni", "python3-psycopg2", "tar"])
    # contrib is in Debian's server package: a member without it could not lead
    assert.eq(packages("db3"), ["postgresql17-server", "postgresql17-contrib", "patroni", "patroni-etcd", "tar"])
    files = {c.args["path"]: c.args["data"] for c in mock.calls("file.content") if c.host == "db3" and "data" in c.args}
    assert.contains(files["/etc/yum.repos.d/pgdg.repo"], "/yum/17/redhat/rhel-9-$basearch\n")
    assert.contains(files["/etc/yum.repos.d/pgdg.repo"], "gpgcheck=1\nrepo_gpgcheck=0\ngpgkey=file:///etc/pki/rpm-gpg/PGDG-RPM-GPG-KEY\n")
    assert.true("/etc/apt/keyrings/pgdg.asc" not in files, "no apt on db3")
    urls = [c.args["url"] for c in mock.calls("http.get")]
    assert.true([u for u in urls if u.endswith("/PGDG-RPM-GPG-KEY-AARCH64-RHEL")] != [], "the yum key of the processor")
    assert.eq([c.args["path"] for c in mock.calls("file.directory") if c.host == "db3" and c.args["path"].endswith("/17")], ["/var/lib/pgsql/17"])

def test_refuses_alpine(ctx):
    installed(systems = {"db2": system("alpine", "alpine", "3.23")})
    hosts = nodes()
    assert.fails(lambda: cluster(hosts, config(hosts)), "db2 runs alpine 3.23")
    assert.eq(mock.calls("file.content") + mock.calls("pkg.package"), [])

def test_sorting(ctx):
    # text sorts the same on every host: no C library decides
    assert.eq(sorting("17"), ["locale: C", "locale-provider: builtin", "builtin-locale: C.UTF-8"])
    assert.eq(sorting("16"), ["locale: C"])

def test_existing_cluster_sorted_by_libc(ctx):
    hosts = nodes()
    installed(systems = MIXED, made = True, unsafe = "app\nold\n")
    assert.fails(lambda: cluster(hosts, config(hosts)), "app, old")
    assert.eq(mock.calls("file.content") + mock.calls("pkg.package"), [])

def test_existing_cluster_that_may_mix(ctx):
    hosts = nodes()
    installed(systems = MIXED, made = True)
    assert.eq(cluster(hosts, config(hosts)), "db1")

def test_existing_cluster_that_is_down(ctx):
    hosts = nodes()
    installed(systems = MIXED, made = True, unsafe = "down")
    assert.fails(lambda: cluster(hosts, config(hosts)), "PostgreSQL runs on none of its members")

def test_made_again_of_the_data(ctx):
    # after uninstall(): PostgreSQL is gone, and its data are there
    hosts = nodes()
    installed(systems = MIXED, made = True, removed = True)
    assert.eq(cluster(hosts, config(hosts)), "db1")
    # the members start together, as they choose their leader among them
    first = [c.host for c in mock.calls("service.service") if c.args["name"] == "patroni" and c.args.get("state") == "started"][:3]
    assert.eq(sorted(first), ["db1", "db2", "db3"])

def test_one_system_keeps_its_sorting(ctx):
    hosts = nodes()
    installed(made = True, unsafe = "app\n")
    assert.eq(cluster(hosts, config(hosts)), "db1")

def test_cluster(ctx):
    installed()
    hosts = nodes()
    assert.eq(cluster(hosts, config(hosts, scope = "main")), "db1")
    downloads = mock.calls("file.download")
    assert.eq([c.args["sha256"] for c in downloads], ["f" * 64] * 3)
    units = {c.host: c.args["data"] for c in mock.calls("file.content") if c.args["path"] == "/etc/systemd/system/etcd.service"}
    assert.contains(units["db2"], "--name=db2 ")
    assert.contains(units["db2"], "--initial-cluster-token=main ")
    sources = [c.args["data"] for c in mock.calls("file.content") if c.args["path"].endswith("pgdg.sources")]
    assert.contains(sources[0], "Suites: noble-pgdg")
    patroni = [c.args["data"] for c in mock.calls("file.content") if c.args["path"] == "/etc/systemd/system/patroni.service"]
    assert.contains(patroni[0], "ExecStart=/usr/bin/patroni /etc/patroni/main.yml")
    # the bootstrap member starts first, alone
    started = [c.host for c in mock.calls("service.service") if c.args["name"] == "patroni" and c.args["state"] == "started"]
    assert.eq(started[0], "db1")
    assert.eq(sorted(started), ["db1", "db1", "db2", "db3"])

def test_no_cluster_of_the_package(ctx):
    installed()
    hosts = nodes()
    cluster(hosts, config(hosts))
    # the server package makes and starts a cluster on 5432 unless told not to
    lines = [c for c in mock.calls("file.line") if c.args["path"] == "/etc/postgresql-common/createcluster.conf"]
    assert.eq(sorted([c.host for c in lines]), ["db1", "db2", "db3"])
    assert.eq(lines[0].args["line"], "create_main_cluster = false")
    for h in hosts:
        names = [c.args["name"] for c in mock.calls("pkg.package") if c.host == h.name]
        assert.true(names.index("postgresql-common") < names.index("postgresql-17"), "postgresql-common first on " + h.name)
    # one made earlier is kept, and never started
    stopped = [c for c in mock.calls("service.service") if c.args["name"] == "postgresql"]
    assert.eq(sorted([c.host for c in stopped]), ["db1", "db2", "db3"])
    assert.eq([(c.args["state"], c.args["enabled"]) for c in stopped], [("stopped", False)] * 3)

def test_patroni_never_stopped(ctx):
    installed()
    hosts = nodes()
    cluster(hosts, config(hosts))
    # its unit takes the place of the package's, under the same name: stopping
    # "the package's" would stop the cluster at every run
    stopped = [c.host for c in mock.calls("service.service") if c.args["name"] == "patroni" and c.args.get("state") == "stopped"]
    assert.eq(stopped, [])

def test_pgdg_key_pinned(ctx):
    installed(fingerprint = "0" * 40)
    hosts = nodes()
    assert.fails(lambda: cluster(hosts, config(hosts)), "not the pinned")
    assert.eq([c for c in mock.calls("pkg.package")], [])

    # the key in place, if there is one, is not replaced
    assert.eq([c for c in mock.calls("file.content") if "keyrings" in c.args["path"]], [])

def test_second_key_refused(ctx):
    installed(fingerprint = PGDG_FINGERPRINT + "\n" + "0" * 40)
    hosts = nodes()
    assert.fails(lambda: cluster(hosts, config(hosts)), "not the pinned")

def test_refuses_what_is_not_a_cluster(ctx):
    installed()
    assert.fails(lambda: cluster(nodes(2), config(nodes(2))), "a cluster has 3 or 5")
    hosts = nodes()
    s = settings(ca = "CA", certs = {}, keys = {}, postgres_password = secret("env:PG"), replicator_password = secret("env:R"))
    assert.fails(lambda: cluster(hosts, s), "no certificate or key for db1")

def test_yum_key_pinned(ctx):
    rocky = system("redhat", "rocky", "9.7")
    installed(fingerprint = "0" * 40, systems = {"db1": rocky, "db2": rocky, "db3": rocky})
    hosts = nodes()
    assert.fails(lambda: cluster(hosts, config(hosts)), "not the pinned D4BF08AE")
    assert.eq(mock.calls("pkg.package"), [])

def test_ready(ctx):
    h = host("db1")
    s = config([h])
    mock.op("cmd.query", returns = {"stdout": READY})
    assert.eq(ready(s, h, 3), "db1")
    mock.op("cmd.query", returns = {"stdout": members_json([("db1", "Leader", "running"), ("db2", "Quorum Standby", "starting")])})
    assert.fails(lambda: ready(s, h, 3), "not ready: db1 Leader running, db2 Quorum Standby starting")
    assert.eq(mock.calls("cmd.query")[0].args["args"], ["/etc/patroni/pg.yml"])

def patronictl_calls():
    return [c.args["args"][1] for c in mock.calls("cmd.sh")]

def test_moves_off_plain_etcd(ctx):
    installed(made = True, plain = True)
    hosts = nodes()
    assert.eq(cluster(hosts, config(hosts)), "db1")
    # paused before the old etcd stops, and resumed once the cluster is whole
    assert.eq(patronictl_calls(), ["pause", "resume"])
    assert.eq(sorted([c.host for c in mock.calls("service.service") if c.args["name"] == "patroni-etcd" and c.args["state"] == "stopped"]), ["db1", "db2", "db3"])
    # the primary first
    assert.eq([c.host for c in mock.calls("service.restart") if c.args["name"] == "patroni"], ["db2", "db1", "db3"])
    assert.eq([c.args["path"] for c in mock.calls("file.absent")], ["/etc/systemd/system/patroni-etcd.service"] * 3)

def test_goes_on_with_a_move(ctx):
    # the run before stopped after the pause: etcd is down, and nothing asks it
    installed(made = True, plain = True, paused = True)
    hosts = nodes()
    cluster(hosts, config(hosts))
    assert.eq(patronictl_calls(), ["resume"])

def test_moves_only_a_whole_cluster(ctx):
    installed(made = True, plain = True, patronictl = members_json([("db1", "Leader", "running")]))
    hosts = nodes()
    assert.fails(lambda: cluster(hosts, config(hosts)), "not ready: db1 Leader running")
    # nor its etcd, its services or its configuration are touched
    assert.eq(mock.calls("service.service") + mock.calls("cmd.sh") + [c for c in mock.calls("file.content") if "pgdg" not in c.args["path"]], [])

def own(simulated = False, other = ""):
    """What makes the certificates and the passwords: nothing in a simulation. The
    hosts have another CA in the file other."""
    old = query("", READY, "", False)

    def answer(c):
        src = c.args["src"]
        if src == "certs/scripts/other.sh":
            return {"returns": {"stdout": "other" if c.args["args"][0] == other else ""}}
        if src == "certs/scripts/public.sh":
            return {"returns": {"stdout": "" if simulated else "PUBLIC %s %s" % (c.host, c.args["args"][0])}}
        if (c.args["script"] or "").startswith("command -v openssl"):
            return {"returns": {"exit_code": 0}}
        return old(c)

    mock.op("cmd.query", answer = answer)
    mock.op("local.write")
    mock.op("local.ca", answer = lambda c: {"returns": {"certificate": "CA " + c.args["dest"]}})
    mock.op("local.certificate", answer = lambda c: {"returns": {"certificate": "FOR " + c.args["public_key"]}})
    mock.op("local.password", changed = simulated)

def test_own_certificates_and_passwords(ctx):
    installed()
    own()
    assert.eq(cluster(nodes(), settings(scope = "shop")), "db1")
    files = {c.args["path"]: c.args for c in mock.calls("file.content") if c.host == "db2"}
    assert.eq({p.split("/")[-1]: files["/etc/patroni/tls/" + p]["data"] for p in ["ca.crt", "etcd-ca.crt", "server.crt", "etcd.crt"]}, {
        "ca.crt": "CA secrets/patroni-shop/ca",
        "etcd-ca.crt": "CA secrets/etcd-shop/ca",
        "server.crt": "FOR PUBLIC db2 /etc/patroni/tls/server.key",
        "etcd.crt": "FOR PUBLIC db2 /etc/patroni/tls/etcd.key",
    })
    assert.eq(files["/etc/etcd/tls/ca.crt"]["data"], "CA secrets/etcd-shop/ca")
    # no private key is sent, and the two certificates that etcd's CA signs are two files
    assert.eq([p for p in files if p.endswith(".key")], [])
    assert.eq(sorted([c.args["dest"] for c in mock.calls("local.certificate") if c.args["name"] == "db2"]), ["secrets/etcd-shop/db2-client.crt", "secrets/etcd-shop/db2.crt", "secrets/patroni-shop/db2.crt"])
    assert.eq(sorted({c.args["dest"]: True for c in mock.calls("local.password")}), ["secrets/patroni-shop/postgres.password", "secrets/patroni-shop/replicator.password"])

def test_another_ca(ctx):
    for path in ["/etc/patroni/tls/ca.crt", "/etc/patroni/tls/etcd-ca.crt"]:
        installed()
        own(other = path)
        assert.fails(lambda: cluster(nodes(), settings()), "another CA made the cluster")
    assert.eq(mock.calls("file.content") + mock.calls("pkg.package"), [])

def test_simulation_of_a_new_cluster(ctx):
    # it neither reads passwords that are not made, nor waits for a cluster
    installed()
    own(simulated = True)
    assert.eq(cluster(nodes(), settings()), "simulated")
    assert.eq([c for c in mock.calls("file.content") if c.args["path"].endswith(".yml")], [])

def test_certificates_that_miss_their_ca(ctx):
    assert.fails(lambda: settings(keys = {"db1": secret("env:K")}), "without the CA")
    assert.fails(lambda: settings(etcd_certs = {"db1": "CERT"}), "without the CA")
    assert.fails(lambda: settings(etcd_endpoints = ["10.0.0.9:2379"]), "needs etcd_ca")

def test_certificates_that_python_refuses(ctx):
    installed()
    old = query("", READY, "", False)

    def answer(c):
        if c.args["src"] == "patroni/scripts/strict.sh":
            return {"returns": {"stdout": "CA cert does not include key usage extension\n" if c.host == "db2" else ""}}
        return old(c)

    mock.op("cmd.query", answer = answer)
    hosts = nodes()
    assert.fails(lambda: cluster(hosts, config(hosts)), "db2: Python 3.13 and later refuse the certificate, or its CA: CA cert does not include key usage extension")
    assert.eq(mock.calls("file.content") + mock.calls("pkg.package"), [])

def test_etcd_elsewhere(ctx):
    installed()
    hosts = nodes()
    apart = [host("e1", address = "10.0.0.9")]
    cluster(hosts, config(hosts + apart, etcd_hosts = apart))
    assert.eq([c.host for c in mock.calls("file.download")], ["e1"])
    installed()
    cluster(hosts, config(hosts, etcd_endpoints = ["10.0.0.9:2379"]))
    assert.eq(len(mock.calls("file.download")), 1)  # that of the first cluster
    assert.fails(lambda: config(hosts, etcd_hosts = apart, etcd_endpoints = ["10.0.0.9:2379"]), "give one of them")

def test_a_running_member_reads_a_change(ctx):
    installed()
    # one that this run starts has read it already
    mock.op("file.content", answer = lambda c: {"changed": c.args["path"].endswith("/pg.yml") and c.host != "db3"})
    mock.op("service.service", answer = lambda c: {"changed": c.host == "db1" and c.args.get("state") == "started"})
    hosts = nodes()
    cluster(hosts, config(hosts, clients = ["10.0.0.9/32"]))
    assert.eq([c.host for c in mock.calls("service.reload")], ["db2"])

def test_database(ctx):
    installed()
    hosts = nodes()
    database(hosts, config(hosts), "keycloak", secret("env:KC"))
    c = mock.calls("cmd.ensure")[0]
    assert.eq((c.host, c.args["args"]), ("db1", ["keycloak", "10.0.0.1"]))
    assert.fails(lambda: database(hosts, config(hosts), "key-cloak", secret("env:KC")), "want letters")
