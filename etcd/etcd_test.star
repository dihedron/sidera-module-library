"""Tests of etcd/cluster.star and etcd/drill.star against mocked operations.

sidera course test etcd
"""

load("//etcd/cluster.star", "cluster", "leader", "settings", "sha256_of")
load("//etcd/drill.star", "drill")

SUMS = "aaaa  etcd-v3.6.18-darwin-arm64.zip\n%s  etcd-v3.6.18-linux-amd64.tar.gz\n%s  etcd-v3.6.18-linux-arm64.tar.gz\n" % ("f" * 64, "e" * 64)

def system(family, id, arch = "x86_64"):
    return {"returns": {"os": {"family": family, "id": id, "version": "1", "name": id + " 1", "kernel": "Linux", "release": "6", "arch": arch, "hostname": "h"}}}

SYSTEMS = {"e1": system("debian", "ubuntu"), "e2": system("redhat", "rocky", arch = "aarch64"), "e3": system("alpine", "alpine")}

def nodes(n = 3):
    return [host("e%d" % i, address = "10.0.0.%d" % i) for i in range(1, n + 1)]

def config(hosts, **kw):
    return settings(ca = "CA PEM", certs = {h.name: "CERT " + h.name for h in hosts}, keys = {h.name: secret("env:KEY_" + h.name) for h in hosts}, **kw)

def query(leads):
    def answer(c):
        if c.args["src"] == "etcd/scripts/installed.sh":
            # there once a run has installed it
            return {"returns": {"stdout": "3.6.18" if mock.calls("pkg.package") else ""}}
        args = c.args["args"]
        if "status" in args:
            # e1 leads until it is stopped
            stopped = [s for s in mock.calls("service.service") if s.args.get("state") == "stopped"]
            return {"returns": {"stdout": json.encode([{"Endpoint": "x", "Status": {"leader": 2 if stopped else leads}}])}}
        if "list" in args:
            return {"returns": {"stdout": json.encode({"members": [{"ID": i, "name": "e%d" % i} for i in range(1, 4)]})}}
        return {"returns": {"stdout": ""}}
    return answer

def installed(systems = SYSTEMS, changed = False, started = False, leads = 1):
    mock.op("facts.gather", answer = lambda c: systems[c.host])
    mock.op("http.get", returns = {"body": SUMS})
    mock.op("cmd.query", answer = query(leads))
    for op in ["file.directory", "file.download", "file.unpack", "file.link", "pkg.package", "user.group", "user.user", "service.restart"]:
        mock.op(op)
    mock.op("file.content", changed = changed)
    mock.op("service.service", answer = lambda c: {"changed": started and c.args.get("state") == "started"})

def test_cluster(ctx):
    installed(started = True, changed = True)
    hosts = nodes()
    assert.eq(cluster(hosts, config(hosts, name = "pg")), ["10.0.0.1:2379", "10.0.0.2:2379", "10.0.0.3:2379"])
    assert.eq({c.host: c.args["sha256"][0] for c in mock.calls("file.download")}, {"e1": "f", "e2": "e", "e3": "f"})
    files = {(c.host, c.args["path"]): c.args for c in mock.calls("file.content")}
    unit = files[("e2", "/etc/systemd/system/etcd.service")]["data"]
    for want in ["Type=notify\n", "User=etcd\n", "--name=e2 ", "--data-dir=/var/lib/etcd/pg ", "--initial-cluster-token=pg ",
                 "--initial-cluster=e1=https://10.0.0.1:2380,e2=https://10.0.0.2:2380,e3=https://10.0.0.3:2380 ",
                 "--client-cert-auth ", "--peer-client-cert-auth", "--trusted-ca-file=/etc/etcd/tls/ca.crt ", "--peer-trusted-ca-file=/etc/etcd/tls/ca.crt "]:
        assert.contains(unit, want)
    # nothing in the clear
    assert.true("http://" not in unit, unit)
    assert.contains(files[("e3", "/etc/init.d/etcd")]["data"], "--client-cert-auth")
    assert.eq(files[("e1", "/etc/etcd/tls/server.key")]["mode"], "0640")
    # a first start is no restart
    assert.eq(mock.calls("service.restart"), [])

def test_change_restarts_in_turn(ctx):
    installed(changed = True)
    hosts = nodes()
    cluster(hosts, config(hosts))
    assert.eq([c.host for c in mock.calls("service.restart")], ["e1", "e2", "e3"])

def test_second_run(ctx):
    installed()
    hosts = nodes(1)
    cluster(hosts, config(hosts))
    assert.eq(mock.calls("service.restart"), [])

def own_ca(simulated = False, other = False):
    """What makes the certificates: nothing in a simulation. The host has another CA
    with other."""
    old = query(1)

    def answer(c):
        src = c.args["src"]
        if src == "certs/scripts/other.sh":
            return {"returns": {"stdout": "other" if other else ""}}
        if src == "certs/scripts/public.sh":
            return {"returns": {"stdout": "" if simulated else "PUBLIC " + c.host}}
        if src == None:
            return {"returns": {"exit_code": 0}}
        return {"returns": {"stdout": ""}} if simulated else old(c)

    mock.op("cmd.query", answer = answer)
    mock.op("cmd.ensure")
    mock.op("local.write")
    mock.op("local.ca", returns = {"certificate": "OWN CA"})
    mock.op("local.certificate", answer = lambda c: {"returns": {"certificate": "FOR " + c.args["public_key"]}})

def test_own_certificates(ctx):
    installed()
    own_ca()
    cluster(nodes(), settings(name = "shop"))
    assert.eq([c.args["dest"] for c in mock.calls("local.ca")], ["secrets/etcd-shop/ca"])
    files = {(c.host, c.args["path"]): c.args for c in mock.calls("file.content")}
    assert.eq(files[("e2", "/etc/etcd/tls/ca.crt")]["data"], "OWN CA")
    assert.eq(files[("e2", "/etc/etcd/tls/server.crt")]["data"], "FOR PUBLIC e2")
    # no private key is sent
    assert.true(("e2", "/etc/etcd/tls/server.key") not in files)
    assert.eq(sorted([c.args["addresses"] for c in mock.calls("local.certificate")]), [["10.0.0.%d" % i, "127.0.0.1"] for i in [1, 2, 3]])

def test_another_ca(ctx):
    installed()
    own_ca(other = True)
    assert.fails(lambda: cluster(nodes(), settings()), "another CA made the cluster")
    assert.eq(mock.calls("file.content") + mock.calls("pkg.package"), [])

def test_simulation_of_a_new_cluster(ctx):
    # it does not wait for members that nobody started
    installed()
    own_ca(simulated = True)
    assert.eq(len(cluster(nodes(), settings())), 3)
    assert.eq(mock.calls("service.restart"), [])

def test_refusals(ctx):
    installed(systems = dict(SYSTEMS, e2 = system("openbsd", "openbsd")))
    hosts = nodes()
    assert.fails(lambda: cluster(hosts, config(hosts)), "e2 runs openbsd 1")
    assert.fails(lambda: cluster(nodes(2), config(hosts)), "a cluster has 1, 3 or 5")
    assert.fails(lambda: cluster(hosts, config(nodes(1))), "no certificate or key for e2")
    assert.fails(lambda: settings(certs = {"e1": "CERT"}), "without the CA")
    for name in ["", "member", "a b", "a/b"]:
        assert.fails(lambda: config(hosts, name = name), "want letters, digits")
    assert.fails(lambda: sha256_of(SUMS, "etcd-v9.tar.gz"), "no published SHA-256")
    assert.eq(mock.calls("file.content") + mock.calls("pkg.package"), [])

def test_no_leader(ctx):
    installed(leads = 0)
    assert.fails(lambda: leader(nodes()), "no leader")

def test_drill(ctx):
    installed()
    assert.eq(drill(nodes()), {"first": "e1", "second": "e2"})
    assert.eq([(c.host, c.args["state"]) for c in mock.calls("service.service")], [("e1", "stopped"), ("e1", "started")])
    assert.fails(lambda: drill(nodes(1)), "needs 3 or 5")

def test_freebsd(ctx):
    freebsd = {"returns": {"os": {"family": "freebsd", "id": "freebsd", "version": "15.2", "name": "FreeBSD 15.2", "kernel": "FreeBSD", "release": "15.2", "arch": "amd64", "hostname": "h"}}}
    installed(systems = dict(SYSTEMS, e3 = freebsd))
    hosts = nodes()
    cluster(hosts, config(hosts))
    assert.eq([c.args["name"] for c in mock.calls("pkg.package") if c.host == "e3"], ["coreos-etcd36"])
    # the package's programs are not replaced
    assert.eq(sorted({c.host: True for c in mock.calls("file.link") + mock.calls("file.download")}), ["e1", "e2"])
    assert.contains([c.args["data"] for c in mock.calls("file.content") if c.args["path"] == "/usr/local/etc/rc.d/etcd"][0], "/usr/local/bin/etcd --name=e3 ")
    # nothing to look up for FreeBSD alone
    installed(systems = {"e1": freebsd})
    before = len(mock.calls("http.get"))
    cluster(nodes(1), config(nodes(1)))
    assert.eq(len(mock.calls("http.get")), before)
