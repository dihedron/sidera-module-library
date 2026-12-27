"""Tests of patroni-lxd/ops.star against a mocked LXD and a mocked cluster."""

load("//lxd-nodes/nodes.star", "OWNER", "connect")
load("//patroni-lxd/ops.star", "restart", "status", "stop_leader")

S = struct(scope = "pg")

def world(names = ["db1", "db2", "db3"], stopped = [], theirs = []):
    """Machines whose power the course changes, and the cluster on those that
    run: the first one leads, and without a majority nobody answers."""
    def state():
        now = {n: "Stopped" if n in stopped else "Running" for n in names}
        for c in mock.calls("lxd.instance"):
            now[c.args["name"]] = c.args["state"].capitalize()
        return now

    def query(c):
        got = {} if "projects" in c.args["path"] else [
            {"name": n, "status": s, "config": {} if n in theirs else {OWNER: "yes"}}
            for n, s in state().items()
        ]
        return {"returns": {"exists": True, "json": json.encode(got)}}

    def cluster(c):
        up = [n for n, s in state().items() if s == "Running"]
        if len(up) * 2 <= len(names):
            return {"fails": "exit_status", "message": "no majority"}
        return {"returns": {"stdout": json.encode([
            {"Member": n, "Role": "Leader" if n == up[0] else "Quorum Standby", "State": "running" if n == up[0] else "streaming"}
            for n in up
        ])}}

    mock.op("lxd.connect")
    mock.op("lxd.query", answer = query)
    mock.op("lxd.instance", returns = {"json": "{}"})
    mock.op("cmd.query", answer = cluster)
    return connect(struct(project = "shop")), [host(n, address = "10.0.0.%d" % (i + 1)) for i, n in enumerate(names)]

def changes():
    return [(c.args["name"], c.args["state"]) for c in mock.calls("lxd.instance")]

def test_status(ctx):
    lx, hosts = world(stopped = ["db1"])
    assert.eq(status(lx, hosts, S), {
        "db1": "Stopped: role unknown",
        "db2": "Running: Leader, running",
        "db3": "Running: Quorum Standby, streaming",
    })
    assert.eq(changes(), [])

def test_status_without_a_majority(ctx):
    lx, hosts = world(stopped = ["db1", "db2"])
    assert.eq(status(lx, hosts, S)["db3"], "Running: role unknown")
    lx, hosts = world(stopped = ["db1", "db2", "db3"])
    assert.eq(status(lx, hosts, S)["db3"], "Stopped: role unknown")

def test_not_the_modules_machines(ctx):
    lx, hosts = world(theirs = ["db2"])
    for f in [status, stop_leader]:
        assert.fails(lambda: f(lx, hosts, S), "in the project shop for: db2")
        assert.fails(lambda: f(lx, [], S), "no host")
    assert.fails(lambda: restart(lx, hosts, S, "db1"), "for: db2")
    assert.eq(changes(), [])

def test_stop_leader(ctx):
    lx, hosts = world()
    assert.eq(stop_leader(lx, hosts, S), {"stopped": "db1", "leader": "db2"})
    assert.eq(changes(), [("db1", "stopped")])

    # a second time there would be no majority left
    assert.fails(lambda: stop_leader(lx, hosts, S), "2 of 3 members run")
    assert.eq(changes(), [("db1", "stopped")])

def test_five_members_spare_two(ctx):
    names = ["db%d" % i for i in range(1, 6)]
    lx, hosts = world(names, stopped = ["db5"])
    assert.eq(stop_leader(lx, hosts, S)["leader"], "db2")
    assert.fails(lambda: stop_leader(lx, hosts, S), "3 of 5 members run")

def test_restart(ctx):
    lx, hosts = world()
    assert.eq(restart(lx, hosts, S, "db2"), "db1")
    assert.eq(changes(), [("db2", "stopped"), ("db2", "running")])
    assert.fails(lambda: restart(lx, hosts, S, "db4"), "db4 is not a member")

def test_restart_with_others_down(ctx):
    # one that runs is not taken down, and one that is down comes back
    lx, hosts = world(stopped = ["db1", "db3"])
    assert.fails(lambda: restart(lx, hosts, S, "db2"), "1 of 3 members run")
    assert.eq(changes(), [])
    assert.eq(restart(lx, hosts, S, "db1"), None)
    assert.eq(restart(lx, hosts, S, "db3"), "db1")
