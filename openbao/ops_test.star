"""Tests of openbao/ops.star against a mocked cluster."""

load("//openbao/ops.star", "rejoin", "status", "stop", "uninstall", "upgrade")

KEYS = [secret("env:K1")]

def nodes(n = 3):
    return [host("bao%d" % i, address = "10.0.0.%d" % i) for i in range(1, n + 1)]

def world(n = 3, out = [], sealed = [], runs = {}, dies = []):
    """n members, of which those in out are stopped and those in sealed are sealed.
    They run 2.7.3, or what runs says. One that starts is sealed until the shares
    come, and those in dies never start again. The first that works is active."""
    now = {h.name: "stopped" if h.name in out else "sealed" if h.name in sealed else "open" for h in nodes(n)}
    release = {h.name: runs.get(h.name, "2.7.3") for h in nodes(n)}

    def restart(c):
        now[c.host] = "stopped" if c.host in dies else "sealed"
        release[c.host] = "2.7.4"
        return {"changed": True}

    def service(c):
        if c.args["state"] == "stopped":
            now[c.host] = "stopped"
        elif now[c.host] == "stopped":
            now[c.host] = "sealed"
        return {"changed": True, "returns": {"active": True}}

    def ensure(c):
        if c.args["src"] == "openbao/scripts/unseal.sh" and now[c.host] == "sealed":
            now[c.host] = "open"
        return {"changed": True}

    def query(c):
        s = now[c.host]
        if s == "stopped":
            return {"fails": "exit_status", "message": "no answer"}
        up = [h for h, state in now.items() if state == "open"]
        return {"returns": {"exit_code": 2 if s == "sealed" else 0, "stdout": json.encode({
            "initialized": True, "sealed": s == "sealed", "is_self": up[:1] == [c.host],
            "version": release[c.host],
        })}}

    system = {"family": "debian", "id": "debian", "version": "13", "name": "Debian 13", "kernel": "Linux", "release": "6", "arch": "x86_64", "hostname": "h"}
    mock.op("facts.gather", returns = {"os": system})
    mock.op("http.get", returns = {"body": "%s  openbao_2.7.4_linux_amd64.tar.gz\n" % ("a" * 64)})
    mock.op("cmd.query", answer = query)
    mock.op("service.service", answer = service)
    mock.op("service.restart", answer = restart)
    mock.op("cmd.ensure", answer = ensure)
    mock.op("file.stat", returns = {"exists": True})
    for op in ["cmd.sh", "file.absent", "file.directory", "file.download"]:
        mock.op(op)

def services():
    return [(c.host, c.args["state"], c.args["enabled"]) for c in mock.calls("service.service")]

def restarts():
    return [c.host for c in mock.calls("service.restart")]

def test_status(ctx):
    world(out = ["bao1"], sealed = ["bao3"])
    assert.eq(status(nodes()), {"leader": "bao2", "members": {"bao1": "no answer", "bao2": "active", "bao3": "sealed"}})
    world(sealed = ["bao1", "bao2", "bao3"])
    assert.eq(status(nodes())["leader"], None)

def test_stop(ctx):
    world()
    assert.eq(stop(nodes(), "bao2"), {"stopped": "bao2", "leader": "bao1"})
    assert.eq(services(), [("bao2", "stopped", False)])

def test_stop_whoever_is_active(ctx):
    world()
    assert.eq(stop(nodes(), "leader"), {"stopped": "bao1", "leader": "bao2"})

def test_stop_keeps_a_majority(ctx):
    world(sealed = ["bao3"])
    assert.fails(lambda: stop(nodes(), "bao2"), "1 of 3 members would work")
    assert.fails(lambda: stop(nodes(), "bao9"), "bao9 is not a member")
    assert.eq(services(), [])
    # one that does not work can go
    assert.eq(stop(nodes(), "bao3")["leader"], "bao1")
    world(n = 5, out = ["bao5"])
    stop(nodes(5), "bao4")
    assert.fails(lambda: stop(nodes(5), "bao3"), "2 of 5 members would work")
    world(sealed = ["bao1", "bao2", "bao3"])
    assert.fails(lambda: stop(nodes(), "leader"), "no member is active")

def test_rejoin(ctx):
    world(out = ["bao1"])
    assert.eq(rejoin(nodes(), "bao1", KEYS)["members"]["bao1"], "active")
    assert.eq(services(), [("bao1", "started", True)])
    # nobody unseals it
    world(out = ["bao1"])
    assert.fails(lambda: rejoin(nodes(), "bao1"), "bao1: sealed")

def test_upgrade(ctx):
    world()
    assert.fails(lambda: upgrade(nodes(), "2.7.4", KEYS), "take a backup")
    assert.eq(restarts(), [])
    assert.eq(upgrade(nodes(), "2.7.4", KEYS, backup_taken = True), {"bao1": "2.7.4", "bao2": "2.7.4", "bao3": "2.7.4"})
    assert.eq(restarts(), ["bao2", "bao3", "bao1"])
    # again: nothing to do, and no backup to ask for
    upgrade(nodes(), "2.7.4", KEYS)
    assert.eq(len(restarts()), 3)

def test_upgrade_goes_on(ctx):
    # it broke off when nobody unsealed bao2
    world(sealed = ["bao2"], runs = {"bao2": "2.7.4"})
    assert.fails(lambda: upgrade(nodes(), "2.7.4", backup_taken = True), "bao2 is not initialized and unsealed")
    upgrade(nodes(), "2.7.4", KEYS, backup_taken = True)
    assert.eq(restarts(), ["bao3", "bao1"])

def test_upgrade_stops_at_the_first_failure(ctx):
    world(dies = ["bao2"])
    assert.fails(lambda: upgrade(nodes(), "2.7.4", KEYS, backup_taken = True), "no answer")
    assert.eq(restarts(), ["bao2"])
    assert.eq([c.host for c in mock.calls("file.download")], ["bao2"])

def test_upgrade_refuses_an_older_release(ctx):
    world(runs = {"bao3": "2.8.0"})
    assert.fails(lambda: upgrade(nodes(), "2.7.4", KEYS, backup_taken = True), "bao3 has 2.8.0")
    assert.eq(restarts(), [])

def test_uninstall(ctx):
    world()
    uninstall(nodes())
    gone = [c.args["path"] for c in mock.calls("file.absent") if c.host == "bao2"]
    assert.true("/usr/local/bin/bao" in gone)
    assert.true("/opt/openbao" not in gone and "/etc/openbao" not in gone, str(gone))

def test_uninstall_with_the_data(ctx):
    world()
    assert.fails(lambda: uninstall(nodes(), data = True), "every secret of openbao for good")
    assert.eq(mock.calls("file.absent"), [])
    uninstall(nodes(), data = True, confirm = "openbao")
    assert.eq([c.args["path"] for c in mock.calls("file.absent") if c.host == "bao2"][-2:], ["/opt/openbao", "/etc/openbao"])
