"""Tests of patroni/drill.star against mocked operations."""

load("//patroni/drill.star", "drill")

def test_drill(ctx):
    hosts = [host("db%d" % i, address = "10.0.0.%d" % i) for i in [1, 2, 3]]

    # the leader is the first that is not stopped; one that is down is not listed
    def answer(c):
        last = {}
        for s in mock.calls("service.service"):
            last[s.host] = s.args["state"]
        up = [h.name for h in hosts if last.get(h.name) != "stopped"]
        return {"returns": {"stdout": json.encode([
            {"Member": n, "Role": "Leader" if n == up[0] else "Quorum Standby", "State": "running" if n == up[0] else "streaming"}
            for n in up
        ])}}

    mock.op("cmd.query", answer = answer)
    for op in ["service.service", "system.reboot"]:
        mock.op(op)
    r = drill(hosts, struct(scope = "pg"))
    assert.eq((r["first"], r["second"]), ("db1", "db2"))
    assert.eq([(c.host, c.args["state"]) for c in mock.calls("service.service")], [("db1", "stopped"), ("db1", "started")])
    assert.eq([c.host for c in mock.calls("system.reboot")], ["db1", "db2", "db3"])
