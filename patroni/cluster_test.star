"""Tests of patroni/cluster.star against mocked operations.

sidera course test patroni
"""

load("//patroni/cluster.star", "PGDG_FINGERPRINT", "cluster", "ready", "settings", "sha256_of")

SUMS = """aaaa  etcd-v3.6.5-darwin-arm64.zip
%s  etcd-v3.6.5-linux-amd64.tar.gz
""" % ("f" * 64)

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

def query(fingerprint, patronictl):
    def answer(c):
        s = c.args["script"]
        if "gpg" in s:
            return {"returns": {"stdout": fingerprint + "\n"}}
        if "os-release" in s:
            return {"returns": {"stdout": "noble\n"}}
        if "patronictl" in s:
            return {"returns": {"stdout": patronictl}}
        return {"returns": {"stdout": ""}}
    return answer

# stand-ins for the templates: course test reads no file of the project
TEMPLATES = {
    "patroni/templates/pgdg.sources": "Suites: {{.codename}}-pgdg",
    "patroni/templates/etcd.service": "--name {{.name}} {{.ip}} --initial-cluster {{.cluster}} --initial-cluster-token {{.scope}} {{.heartbeat}} {{.election}}",
    "patroni/templates/patroni.service": "{{.scope}}",
    "patroni/templates/patroni.yml": "{{.scope}} {{.name}} {{.ip}} {{.etcd_hosts}} {{.peers}} {{.priority}} {{.postgres}}",
}

def installed(fingerprint = PGDG_FINGERPRINT, patronictl = READY):
    mock.op("local.read", answer = lambda c: {"returns": {"content": TEMPLATES[c.args["src"]]}})
    mock.op("http.get", answer = lambda c: {"returns": {"body": SUMS if c.args["url"].endswith("SHA256SUMS") else "KEY"}})
    mock.op("cmd.query", answer = query(fingerprint, patronictl))
    for op in ["file.content", "file.download", "file.unpack", "file.link", "file.directory", "pkg.package", "service.service"]:
        mock.op(op)

def test_sha256_of(ctx):
    assert.eq(sha256_of(SUMS, "etcd-v3.6.5-linux-amd64.tar.gz"), "f" * 64)
    assert.fails(lambda: sha256_of(SUMS, "etcd-v9.tar.gz"), "no published SHA-256")

def test_cluster(ctx):
    installed()
    hosts = nodes()
    assert.eq(cluster(hosts, config(hosts, scope = "main")), "db1")
    downloads = mock.calls("file.download")
    assert.eq([c.args["sha256"] for c in downloads], ["f" * 64] * 3)
    units = {c.host: c.args["data"] for c in mock.calls("file.content") if c.args["path"] == "/etc/systemd/system/patroni-etcd.service"}
    assert.contains(units["db2"], "--name db2 ")
    assert.contains(units["db2"], "db1=http://10.0.0.1:2380,db2=http://10.0.0.2:2380,db3=http://10.0.0.3:2380")
    assert.contains(units["db2"], "--initial-cluster-token main")
    sources = [c.args["data"] for c in mock.calls("file.content") if c.args["path"].endswith("pgdg.sources")]
    assert.contains(sources[0], "Suites: noble-pgdg")
    # the bootstrap member starts first, alone
    started = [c.host for c in mock.calls("service.service") if c.args["name"] == "patroni" and c.args["state"] == "started"]
    assert.eq(started[0], "db1")
    assert.eq(len(started), 4)

def test_pgdg_key_pinned(ctx):
    installed(fingerprint = "0" * 40)
    hosts = nodes()
    assert.fails(lambda: cluster(hosts, config(hosts)), "not the pinned")
    assert.eq([c for c in mock.calls("pkg.package")], [])

def test_refuses_what_is_not_a_cluster(ctx):
    installed()
    assert.fails(lambda: cluster(nodes(2), config(nodes(2))), "a cluster has 3 or 5")
    hosts = nodes()
    s = settings(ca = "", certs = {}, keys = {}, postgres_password = secret("env:PG"), replicator_password = secret("env:R"))
    assert.fails(lambda: cluster(hosts, s), "no certificate or key for db1")

def test_ready(ctx):
    h = host("db1")
    s = config([h])
    mock.op("cmd.query", returns = {"stdout": READY})
    assert.eq(ready(s, h, 3), "db1")
    mock.op("cmd.query", returns = {"stdout": members_json([("db1", "Leader", "running"), ("db2", "Quorum Standby", "starting")])})
    assert.fails(lambda: ready(s, h, 3), "not ready: db1 Leader running, db2 Quorum Standby starting")
    assert.eq(mock.calls("cmd.query")[0].args["args"], ["/etc/patroni/pg.yml"])
