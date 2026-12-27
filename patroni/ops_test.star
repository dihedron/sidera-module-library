"""Tests of patroni/ops.star against a mocked cluster."""

load("//patroni/ops.star", "rejoin", "status", "stop", "uninstall", "upgrade")

S = struct(scope = "pg", pg_major = "17")
OLD, NEW = ("17.10", "5.0.0"), ("17.12", "5.0.1")

def world(n = 3, out = [], lags = [], leads = "db1", etcd = True, runs = {}, has = {}, stuck = []):
    """n members, of which those in out are stopped and those in lags do not
    stream. The mock follows what the course does to them: it stops, starts,
    renews and restarts members, and gives the lead to another one."""
    hosts = [host("db%d" % i, address = "10.0.0.%d" % i) for i in range(1, n + 1)]
    names = [h.name for h in hosts]

    def services(name):
        return [c.args["state"] for c in mock.calls("service.service") if c.host == name and c.args["name"] == "patroni"]

    def up(name):
        last = services(name)
        return last[-1] == "started" if last else name not in out

    def leader():
        now = leads
        for c in mock.calls("cmd.sh"):
            if "switchover" in (c.args.get("args") or []):
                now = [n for n in names if n != now and up(n)][0]
        return now

    def lagging(name):
        again = [c for c in mock.calls("cmd.sh") if "reinit" in (c.args.get("args") or []) and name in c.args["args"]]
        return name in lags and not again

    def renewed(name, op):
        return [c for c in mock.calls(op) if c.host == name]

    def query(c):
        if not etcd:
            return {"fails": "exit_status", "message": "no majority"}
        if c.args.get("src") == "patroni/scripts/versions.sh":
            old, there = runs.get(c.host, OLD), has.get(c.host, OLD)
            there = NEW if renewed(c.host, "pkg.package") else there
            now = there if renewed(c.host, "service.restart") and c.host not in stuck else old
            return {"returns": {"stdout": "\n".join([now[0], there[0], now[1], there[1]])}}
        if "etcd" in (c.args.get("src") or ""):
            return {"returns": {"stdout": ""}}
        return {"returns": {"stdout": json.encode([
            {"Member": n, "Role": "Leader" if n == leader() else "Quorum Standby", "State": "running" if n == leader() else "starting" if lagging(n) else "streaming"}
            for n in names if up(n)
        ])}}

    mock.op("facts.gather", answer = lambda c: {"returns": {"os": {"family": "redhat" if c.host == "db3" else "debian", "id": "x", "version": "9", "name": "x 9", "kernel": "Linux", "release": "6", "arch": "x86_64", "hostname": "h"}}})
    mock.op("cmd.query", answer = query)
    mock.op("service.service", answer = lambda c: {"returns": {"active": c.args["state"] == "started"}})
    mock.op("pkg.package", answer = lambda c: {"changed": runs.get(c.host, OLD) != NEW})
    mock.op("file.stat", returns = {"exists": True})
    for op in ["cmd.sh", "file.absent", "service.restart"]:
        mock.op(op)
    return hosts

def ctl():
    return [c.args["args"][1] for c in mock.calls("cmd.sh") if c.args.get("args")]

def test_status(ctx):
    hosts = world(out = ["db1"], leads = "db2")
    assert.eq(status(hosts, S), {
        "leader": "db2",
        "members": {"db1": "not in the cluster", "db2": "Leader, running", "db3": "Quorum Standby, streaming"},
    })
    assert.eq(mock.calls("service.service") + mock.calls("cmd.sh"), [])

def test_status_without_etcd(ctx):
    hosts = world(etcd = False)
    assert.eq(status(hosts, S), {"leader": None, "members": {"db1": "unknown", "db2": "unknown", "db3": "unknown"}})
    assert.fails(lambda: stop(hosts, S, "db2"), "does not answer")
    assert.eq(mock.calls("service.service"), [])

def test_stop_a_standby(ctx):
    hosts = world()
    assert.eq(stop(hosts, S, "db2"), {"stopped": "db2", "leader": "db1"})
    c = mock.calls("service.service")[0]
    assert.eq((c.host, c.args["state"], c.args["enabled"]), ("db2", "stopped", False))
    assert.eq(ctl(), [])
    # again: it stays stopped
    assert.eq(stop(hosts, S, "db2")["leader"], "db1")

def test_stop_the_leader(ctx):
    hosts = world()
    assert.eq(stop(hosts, S, "db1"), {"stopped": "db1", "leader": "db2"})
    assert.eq(ctl(), ["switchover"])

def test_stop_whoever_leads(ctx):
    hosts = world()
    assert.eq(stop(hosts, S, "leader"), {"stopped": "db1", "leader": "db2"})

def test_stop_keeps_a_majority(ctx):
    hosts = world(out = ["db3"])
    assert.fails(lambda: stop(hosts, S, "db2"), "1 of 3 members would work")
    # one that does not stream does not count
    hosts = world(lags = ["db3"])
    assert.fails(lambda: stop(hosts, S, "db1"), "1 of 3 members would work")
    # but it can be stopped itself
    assert.eq(stop(hosts, S, "db3")["leader"], "db1")
    assert.fails(lambda: stop(hosts, S, "db4"), "db4 is not a member: want one of db1, db2, db3")
    assert.eq(ctl(), [])

def test_five_members_spare_two(ctx):
    hosts = world(n = 5)
    stop(hosts, S, "db5")
    stop(hosts, S, "db4")
    assert.fails(lambda: stop(hosts, S, "db3"), "2 of 5 members would work")

def test_rejoin(ctx):
    hosts = world(out = ["db3"])
    assert.eq(rejoin(hosts, S, "db3")["members"]["db3"], "Quorum Standby, streaming")
    c = mock.calls("service.service")[0]
    assert.eq((c.host, c.args["state"], c.args["enabled"]), ("db3", "started", True))
    assert.fails(lambda: rejoin(hosts, S, "db4"), "not a member")

def test_rejoin_one_that_cannot_follow(ctx):
    hosts = world(out = ["db3"], lags = ["db3"])
    assert.fails(lambda: rejoin(hosts, S, "db3"), "give reinit = true")
    assert.eq(ctl(), [])
    assert.eq(rejoin(hosts, S, "db3", reinit = True)["members"]["db3"], "Quorum Standby, streaming")
    assert.eq(ctl(), ["reinit"])

def test_never_reinit_the_leader(ctx):
    hosts = world()
    assert.fails(lambda: rejoin(hosts, S, "db1", reinit = True), "db1 leads")
    assert.eq(ctl(), [])

def test_upgrade(ctx):
    hosts = world()
    r = upgrade(hosts, S)
    assert.eq(r["leader"], "db2")
    assert.eq(r["versions"], {n: "PostgreSQL 17.12, Patroni 5.0.1" for n in ["db1", "db2", "db3"]})
    # the old leader last, once it is a standby
    assert.eq([c.host for c in mock.calls("service.restart")], ["db2", "db3", "db1"])
    assert.eq(ctl(), ["switchover"])
    assert.eq([c.args["names"] for c in mock.calls("pkg.package") if c.host == "db3"], [["postgresql17-server", "postgresql17-contrib"], ["patroni", "patroni-etcd"]])

def test_upgrade_to_a_version(ctx):
    hosts = world()
    upgrade(hosts, S, pg_version = "17.12", patroni_version = "5.0.1")
    assert.eq([(c.args["name"], c.args["version"]) for c in mock.calls("pkg.package") if c.host == "db2"], [("postgresql-17", "17.12"), ("patroni", "5.0.1")])

def test_upgrade_twice(ctx):
    now = {n: NEW for n in ["db1", "db2", "db3"]}
    hosts = world(runs = now, has = now)
    assert.eq(upgrade(hosts, S)["leader"], "db1")
    assert.eq(ctl() + mock.calls("service.restart"), [])

def test_upgrade_goes_on(ctx):
    # the standbys are done, and the leader is not
    now = {n: NEW for n in ["db2", "db3"]}
    hosts = world(runs = now, has = now)
    upgrade(hosts, S)
    assert.eq(ctl(), ["switchover"])
    assert.eq([c.host for c in mock.calls("service.restart")], ["db1"])

def test_upgrade_stops_at_the_first_failure(ctx):
    hosts = world(stuck = ["db2"])
    assert.fails(lambda: upgrade(hosts, S), "db2 still runs PostgreSQL 17.10")
    assert.eq([c.host for c in mock.calls("service.restart")], ["db2"])
    assert.eq(ctl(), [])

def test_upgrade_refusals(ctx):
    hosts = world()
    assert.fails(lambda: upgrade(hosts, S, pg_version = "18.1"), "a new major version needs pg_upgrade")
    assert.fails(lambda: upgrade(hosts, S, pg_version = "17.9"), "runs PostgreSQL 17.10, newer than 17.9")
    assert.fails(lambda: upgrade(hosts, S, patroni_version = "4.1.0"), "runs Patroni 5.0.0, newer than 4.1.0")
    hosts = world(out = ["db3"])
    assert.fails(lambda: upgrade(hosts, S), "not ready")
    assert.eq(mock.calls("pkg.package"), [])

def test_uninstall(ctx):
    hosts = world(leads = "db2")
    uninstall(hosts, S)
    # the leader last
    assert.eq([c.host for c in mock.calls("service.service")], ["db1", "db3", "db2"])
    assert.eq([c.args["names"] for c in mock.calls("pkg.package")][:2], [["postgresql-17", "patroni"], ["postgresql17-server", "postgresql17-contrib", "patroni", "patroni-etcd"]])
    paths = [c.args["path"] for c in mock.calls("file.absent")]
    assert.eq([p for p in paths if p.startswith("/var/lib") or p.startswith("/etc/patroni") or "etcd" in p], [])

def test_uninstall_with_the_data(ctx):
    hosts = world()
    assert.fails(lambda: uninstall(hosts, S, etcd_hosts = hosts, data = True), "for good")
    assert.eq(mock.calls("file.absent") + mock.calls("service.service"), [])
    uninstall(hosts, S, etcd_hosts = hosts, data = True, confirm = "pg")
    paths = [c.args["path"] for c in mock.calls("file.absent") if c.host == "db3"]
    for want in ["/var/lib/pgsql/17/pg", "/var/lib/pgsql/17/pgpass", "/etc/patroni/pg.yml", "/etc/patroni/tls", "/var/lib/etcd/pg", "/etc/etcd/tls"]:
        assert.contains(paths, want)
