"""Tests of kafka/drill.star against mocked operations."""

load("//kafka/drill.star", "drill")

def test_drill(ctx):
    hosts = [host("k%d" % i, address = "10.0.0.%d" % i) for i in [1, 2, 3]]

    # the active controller is the first that is not stopped
    def answer(c):
        last = {}
        for s in mock.calls("service.service"):
            last[s.host] = s.args["state"]
        up = [i for i in [1, 2, 3] if last.get("k%d" % i) != "stopped"]
        lines = ["controller %d %s %d" % (i, "Leader" if i == up[0] else "Follower", 100000 if i in up else 0) for i in [1, 2, 3]]
        return {"returns": {"stdout": "\n".join(lines + ["broker %d" % i for i in up])}}

    mock.op("cmd.query", answer = answer)
    for op in ["service.service", "system.reboot"]:
        mock.op(op)
    r = drill(hosts)
    assert.eq((r["first"], r["second"]), ("k1", "k2"))
    assert.eq([(c.host, c.args["state"]) for c in mock.calls("service.service")], [("k1", "stopped"), ("k1", "started")])
    assert.eq([c.host for c in mock.calls("system.reboot")], ["k1", "k2", "k3"])
