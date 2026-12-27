"""Tests of etcd/ops.star, and of what cluster() refuses, against a mocked cluster."""

load("//etcd/cluster.star", "allowed", "cluster", "settings")
load("//etcd/ops.star", "uninstall", "upgrade")

def world(families = ["debian", "redhat", "alpine"], runs = "3.6.5", has = "", want = "3.6.18", stuck = "", package = "3.6.17", skipped = False):
    """Three members, of which e1 leads. New programs come with file.link, or
    with pkg.package on FreeBSD, and run after service.restart."""
    hosts = [host("e%d" % (i + 1), address = "10.0.0.%d" % (i + 1)) for i in range(len(families))]

    def installed(name):
        if [c for c in mock.calls("file.link") if c.host == name] or (families[int(name[1:]) - 1] == "freebsd" and [c for c in mock.calls("pkg.package") if c.host == name]):
            return package if families[int(name[1:]) - 1] == "freebsd" else want
        return has or runs

    def query(c):
        src, args = c.args["src"], c.args.get("args") or []
        if src == "etcd/scripts/installed.sh":
            out = installed(c.host)
        elif src == "etcd/scripts/releases.sh":
            out = "/opt/etcd-v3.6.4\n/opt/etcd-v3.6.5\n"
        elif "status" in args:
            new = c.host != stuck and [r for r in mock.calls("service.restart") if r.host == c.host]
            out = json.encode([{"Status": {"leader": 1, "version": installed(c.host) if new else runs}}])
        elif "list" in args:
            out = json.encode({"members": [{"ID": i + 1, "name": h.name} for i, h in enumerate(hosts)]})
        else:
            out = ""
        return {"returns": {"stdout": out}}

    mock.op("facts.gather", answer = lambda c: {"returns": {"os": {"family": families[int(c.host[1:]) - 1], "id": "x", "version": "1", "name": "x 1", "kernel": "Linux", "release": "6", "arch": "x86_64", "hostname": "h"}}})
    mock.op("http.get", returns = {"body": "%s  etcd-v%s-linux-amd64.tar.gz\n" % ("f" * 64, want)})
    mock.op("cmd.query", answer = query)
    mock.op("file.stat", returns = {"exists": True})
    mock.op("file.link", changed = not has)
    mock.op("pkg.package", answer = lambda c: {"changed": c.args.get("name") != "tar"})
    for op in ["file.directory", "file.download", "file.unpack", "file.absent", "service.service", "service.restart", "cmd.sh"]:
        mock.op(op)
    return hosts

def restarts():
    return [c.host for c in mock.calls("service.restart")]

def test_upgrade_leader_last(ctx):
    hosts = world()
    assert.eq(upgrade(hosts, "3.6.18"), {"e1": "3.6.18", "e2": "3.6.18", "e3": "3.6.18"})
    assert.eq(restarts(), ["e2", "e3", "e1"])

def test_upgrade_goes_on(ctx):
    # the programs are there, and no member runs them yet
    hosts = world(has = "3.6.18")
    upgrade(hosts, "3.6.18")
    assert.eq(restarts(), ["e2", "e3", "e1"])

def test_upgrade_twice(ctx):
    hosts = world(runs = "3.6.18", has = "3.6.18")
    upgrade(hosts, "3.6.18")
    assert.eq(restarts(), [])

def test_upgrade_stops_at_the_first_failure(ctx):
    hosts = world(stuck = "e2")
    assert.fails(lambda: upgrade(hosts, "3.6.18"), "e2 runs 3.6.5, and has 3.6.18 installed")
    assert.eq(restarts(), ["e2"])
    assert.eq([c.host for c in mock.calls("file.link")], ["e2"] * 3)

def test_upgrade_refusals(ctx):
    hosts = world(want = "3.7.5")
    assert.fails(lambda: upgrade(hosts, "3.6.4"), "newer than 3.6.4: a downgrade is refused")
    assert.fails(lambda: upgrade(hosts, "3.8.0"), "one minor version at a time")
    assert.fails(lambda: upgrade(hosts, "4.0.0"), "one minor version at a time")
    assert.fails(lambda: upgrade(hosts, "3.7"), "want three numbers")
    assert.fails(lambda: upgrade(hosts, "v3.7.5"), "is not a version")
    assert.fails(lambda: upgrade(hosts, "3.7.5"), "backup_taken")
    assert.eq(restarts() + mock.calls("file.link"), [])
    assert.eq(upgrade(hosts, "3.7.5", backup_taken = True)["e1"], "3.7.5")

def test_upgrade_freebsd(ctx):
    # the package has another last number than the one asked for
    hosts = world(families = ["debian", "debian", "freebsd"])
    assert.eq(upgrade(hosts, "3.6.18")["e3"], "3.6.17")
    p = struct(family = "freebsd")
    allowed(hosts[2], p, "3.6.17", "3.6.5")
    assert.fails(lambda: allowed(hosts[2], p, "3.6.17", "3.5.30"), "a downgrade")

def test_install_is_no_downgrade(ctx):
    hosts = world(runs = "3.6.18")
    s = settings(ca = "CA", certs = {h.name: "" for h in hosts}, keys = {h.name: secret("env:K") for h in hosts}, version = "3.6.5")
    assert.fails(lambda: cluster(hosts, s), "e1 has 3.6.18, newer than 3.6.5")
    assert.eq(mock.calls("file.directory"), [])

def gone(name):
    return [c.args["path"] for c in mock.calls("file.absent") if c.host == name]

def test_uninstall(ctx):
    hosts = world(families = ["debian", "alpine", "freebsd"])
    uninstall(hosts)
    assert.eq(gone("e1"), ["/etc/systemd/system/etcd.service", "/usr/local/bin/etcd", "/usr/local/bin/etcdctl", "/usr/local/bin/etcdutl", "/opt/etcd-v3.6.4", "/opt/etcd-v3.6.5", "/var/cache/etcd"])
    assert.eq(gone("e2")[0], "/etc/init.d/etcd")
    assert.eq(gone("e3"), ["/usr/local/etc/rc.d/etcd"])
    assert.eq([(c.host, c.args["name"], c.args["state"]) for c in mock.calls("pkg.package")], [("e3", "coreos-etcd36", "absent")])

def test_uninstall_with_the_data(ctx):
    hosts = world()
    for confirm in ["", "pg"]:
        assert.fails(lambda: uninstall(hosts, data = True, confirm = confirm), "give confirm = \"etcd\"")
    assert.eq(mock.calls("file.absent") + mock.calls("service.service"), [])
    uninstall(hosts, data = True, confirm = "etcd")
    assert.eq(gone("e1")[-2:], ["/var/lib/etcd/etcd", "/etc/etcd/tls"])
