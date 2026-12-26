"""Tests of openbao/drill.star against mocked operations."""

load("//openbao/drill.star", "drill")

def test_drill(ctx):
    hosts = [host("bao%d" % i, address = "10.0.0.%d" % i) for i in [1, 2, 3]]

    # the active member is the first that is not stopped
    def answer(c):
        last = {}
        for s in mock.calls("service.service"):
            last[s.host] = s.args["state"]
        up = [h.name for h in hosts if last.get(h.name) != "stopped"]
        return {"returns": {"stdout": json.encode({"initialized": True, "sealed": False, "is_self": c.host == up[0]})}}

    mock.op("cmd.query", answer = answer)
    for op in ["cmd.ensure", "service.service", "system.reboot"]:
        mock.op(op)
    r = drill(hosts, [secret("env:K1")])
    assert.eq((r["first"], r["second"]), ("bao1", "bao2"))
    assert.eq([(c.host, c.args["state"]) for c in mock.calls("service.service")], [("bao1", "stopped"), ("bao1", "started")])
    assert.eq([c.host for c in mock.calls("system.reboot")], ["bao1", "bao2", "bao3"])
