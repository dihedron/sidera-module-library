"""Tests of kafka/ops.star against a mocked cluster."""

load("//kafka/ops.star", "rejoin", "status", "stop", "uninstall", "upgrade")

def nodes(n = 3):
    return [host("k%d" % i, address = "10.0.0.%d" % i) for i in range(1, n + 1)]

def world(out = [], lagging = [], have = {}, runs = {}, fails = []):
    """Three members: those stopped, the partitions that lack a replica, the releases
    they have and run (4.3.2 by default), and those that do not start again. The
    first one that runs is the active controller."""
    def last(host, op):
        return [c for c in mock.calls(op) if c.host == host][-1:]

    def up(h):
        if h in fails and last(h, "service.restart"):
            return False
        asked = [c.args["state"] for c in mock.calls("service.service") if c.host == h and c.args.get("state")]
        return asked[-1] == "started" if asked else h not in out

    def has(h):
        l = last(h, "file.link")
        return l[0].args["target"].split("-")[-1] if l else have.get(h, "4.3.2")

    def query(c):
        src = c.args["src"]
        if src == "kafka/scripts/installed.sh":
            return {"returns": {"stdout": has(c.host)}}
        if src == "kafka/scripts/running.sh":
            return {"returns": {"stdout": has(c.host) if last(c.host, "service.restart") else runs.get(c.host, "4.3.2")}}
        if src == "kafka/scripts/releases.sh":
            return {"returns": {"stdout": "/opt/kafka_2.13-4.3.2\n/opt/kafka_2.13-4.4.0\n"}}
        working = [i for i in [1, 2, 3] if up("k%d" % i)]
        if not up(c.host) or len(working) < 2:
            return {"fails": "exit_status", "message": "no answer"}
        return {"returns": {"stdout": "\n".join(
            ["controller %d %s %d" % (i, "Leader" if i == working[0] else "Follower", 100000 if i in working else 0) for i in [1, 2, 3]] +
            ["broker %d" % i for i in working] + ["lagging " + l for l in lagging],
        )}}

    system = {"family": "debian", "id": "debian", "version": "13", "name": "Debian 13", "kernel": "Linux", "release": "6", "arch": "x86_64", "hostname": "h"}
    mock.op("facts.gather", returns = {"os": system})
    mock.op("cmd.query", answer = query)
    mock.op("file.stat", returns = {"exists": True})
    mock.op("file.link", answer = lambda c: {"changed": have.get(c.host, "4.3.2") != c.args["target"].split("-")[-1]})
    mock.op("service.service", returns = {"active": True}, changed = True)
    for op in ["cmd.ensure", "cmd.sh", "file.absent", "file.directory", "file.download", "file.unpack", "service.restart"]:
        mock.op(op)

def stopped():
    return [c.host for c in mock.calls("service.service") if c.args.get("state") == "stopped"]

def test_status(ctx):
    world(out = ["k1"], lagging = ["orders-0"])
    assert.eq(status(nodes()), {"leader": "k2", "members": {"k1": "stopped", "k2": "active controller", "k3": "in the cluster"}, "lagging": 1})
    world(out = ["k1", "k2"])
    assert.eq(status(nodes())["members"]["k3"], "unknown")

def test_stop_the_active_controller(ctx):
    world()
    assert.eq(stop(nodes(), "k1"), {"stopped": "k1", "leader": "k2"})
    assert.eq([(c.host, c.args["state"], c.args["enabled"]) for c in mock.calls("service.service")], [("k1", "stopped", False)])
    # one is out: a second one is too many, whoever leads
    assert.fails(lambda: stop(nodes(), "leader"), "k1 is out already")

def test_stop_whoever_leads(ctx):
    world()
    assert.eq(stop(nodes(), "leader"), {"stopped": "k1", "leader": "k2"})

def test_stop_refuses(ctx):
    world(out = ["k3"])
    assert.fails(lambda: stop(nodes(), "k1"), "k3 is out already")
    assert.fails(lambda: stop(nodes(), "k9"), "k9 is not a member")
    world(lagging = ["orders-0"])
    assert.fails(lambda: stop(nodes(), "k1"), "such as orders-0")
    world(out = ["k2", "k3"])
    assert.fails(lambda: stop(nodes(), "k1"), "does not answer")
    assert.eq(stopped(), [])

def test_stop_twice(ctx):
    # one that is out already takes nothing from the cluster
    world(out = ["k3"], lagging = ["orders-0"])
    assert.eq(stop(nodes(), "k3")["leader"], "k1")

def test_rejoin(ctx):
    world(out = ["k3"])
    assert.eq(rejoin(nodes(), "k3")["members"]["k3"], "in the cluster")
    assert.eq([(c.host, c.args["state"], c.args["enabled"]) for c in mock.calls("service.service")], [("k3", "started", True)])

def test_upgrade(ctx):
    world()
    assert.eq(upgrade(nodes(), "4.4.0"), {"k1": "4.4.0", "k2": "4.4.0", "k3": "4.4.0"})
    # the active controller last
    assert.eq([c.host for c in mock.calls("service.restart")], ["k2", "k3", "k1"])
    assert.eq(mock.calls("cmd.ensure"), [])
    upgrade(nodes(), "4.4.0", finalize = True)
    assert.eq(mock.calls("cmd.ensure")[0].args["args"], ["10.0.0.1:9092", "4.4.0"])

def test_upgrade_goes_on(ctx):
    # k2 is done; k3 has the new programs and still runs the old ones
    world(have = {"k2": "4.4.0", "k3": "4.4.0"}, runs = {"k2": "4.4.0"})
    upgrade(nodes(), "4.4.0")
    assert.eq([c.host for c in mock.calls("service.restart")], ["k3", "k1"])

def test_upgrade_stops_at_the_first_failure(ctx):
    world(fails = ["k2"])
    assert.fails(lambda: upgrade(nodes(), "4.4.0"), "k2")
    assert.eq([c.host for c in mock.calls("service.restart")], ["k2"])

def test_upgrade_refuses(ctx):
    world(out = ["k3"])
    assert.fails(lambda: upgrade(nodes(), "4.4.0"), "k3")
    world(have = {"k3": "4.5.0"})
    assert.fails(lambda: upgrade(nodes(), "4.4.0"), "k3 has 4.5.0")
    assert.eq(mock.calls("file.link") + mock.calls("service.restart"), [])

def test_uninstall(ctx):
    world()
    uninstall(nodes())
    assert.eq(stopped()[0], "k1")
    gone = [c.args["path"] for c in mock.calls("file.absent") if c.host == "k2"]
    for want in ["/opt/kafka", "/opt/kafka_2.13-4.3.2", "/opt/kafka_2.13-4.4.0"]:
        assert.true(want in gone, want)
    for kept in ["/var/lib/kafka", "/etc/kafka"]:
        assert.true(kept not in gone, kept)

def test_uninstall_with_the_data(ctx):
    world()
    assert.fails(lambda: uninstall(nodes(), data = True), "for good: give confirm")
    assert.eq(mock.calls("file.absent"), [])
    uninstall(nodes(), data = True, confirm = "kafka")
    gone = [c.args["path"] for c in mock.calls("file.absent") if c.host == "k2"]
    assert.eq(gone[-2:], ["/var/lib/kafka", "/etc/kafka"])
