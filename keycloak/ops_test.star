"""Tests of keycloak/ops.star against a mocked cluster."""

load("//keycloak/ops.star", "rejoin", "status", "stop", "uninstall", "upgrade")

def nodes(n = 3):
    return [host("kc%d" % i, address = "10.0.0.%d" % i) for i in range(1, n + 1)]

def world(out = [], have = {}, left = [], dies = []):
    """Three hosts with 26.8.3, or the release in have. Those in out are stopped,
    those in left have an upgrade that broke off, and those in dies do not start.

    Returns what happened, in order: (host, stopped, started or the release)."""
    now = {h.name: h.name not in out for h in nodes()}
    runs = {h.name: have.get(h.name, "26.8.3") for h in nodes()}
    old = {n: True for n in left}
    done = []

    def service(c):
        state = c.args.get("state")
        if state:
            on = state == "started"
            if on != now[c.host]:
                done.append((c.host, state))
            now[c.host] = on and c.host not in dies
        return {"changed": True, "returns": {"active": True}}

    def query(c):
        if c.args.get("src") == "keycloak/scripts/version.sh":
            return {"returns": {"stdout": runs[c.host]}}
        if c.args.get("src") == "keycloak/scripts/reaches.sh":
            return {"returns": {"stdout": ""}}
        return {} if now[c.host] else {"fails": "exit_status", "message": "no answer"}

    def ensure(c):
        assert.true(not now[c.host])
        runs[c.host] = c.args["args"][0]
        old.pop(c.host, None)
        done.append((c.host, c.args["args"][0]))
        return {"changed": True}

    mock.op("facts.gather", returns = {"os": {"family": "debian", "id": "debian", "version": "13", "name": "Debian 13", "kernel": "Linux", "release": "6", "arch": "x86_64", "hostname": "h"}})
    mock.op("cmd.query", answer = query)
    mock.op("cmd.ensure", answer = ensure)
    mock.op("service.service", answer = service)
    mock.op("file.stat", answer = lambda c: {"returns": {"exists": c.host in old if c.args["path"] == "/opt/keycloak.old" else True}})
    for op in ["cmd.sh", "file.absent", "file.directory", "file.download"]:
        mock.op(op)
    return done

def replaced(name, version = "26.8.4"):
    return [(name, "stopped"), (name, version), (name, "started")]

def test_status(ctx):
    world(out = ["kc2"])
    assert.eq(status(nodes()), {"members": {"kc1": "serves", "kc2": "no answer", "kc3": "serves"}})

def test_stop(ctx):
    done = world()
    assert.eq(stop(nodes(), "kc1")["members"]["kc1"], "no answer")
    assert.eq(done, [("kc1", "stopped")])
    stop(nodes(), "kc1")  # again
    assert.fails(lambda: stop(nodes(), "kc9"), "kc9 is not a host of Keycloak")

def test_stop_leaves_one_that_serves(ctx):
    done = world(out = ["kc1", "kc2"])
    assert.fails(lambda: stop(nodes(), "kc3"), "without kc3 nobody would serve")
    stop(nodes(), "kc1")
    assert.eq(done, [])

def test_rejoin(ctx):
    done = world(out = ["kc2", "kc3"])
    assert.eq(rejoin(nodes(), "kc2")["members"], {"kc1": "serves", "kc2": "serves", "kc3": "no answer"})
    assert.eq(done, [("kc2", "started")])
    reached = [(c.host, c.args["args"][0]) for c in mock.calls("cmd.query") if c.args.get("src") == "keycloak/scripts/reaches.sh" and c.args["args"][1] == "7800"]
    assert.eq(reached, [("kc2", "10.0.0.1"), ("kc1", "10.0.0.2")])

def test_upgrade_within_a_minor_release(ctx):
    done = world()
    assert.eq(upgrade(nodes(), "26.8.4"), {"kc1": "26.8.4", "kc2": "26.8.4", "kc3": "26.8.4"})
    assert.eq(done, replaced("kc1") + replaced("kc2") + replaced("kc3"))

def test_upgrade_again(ctx):
    done = world(have = {n: "26.8.4" for n in ["kc1", "kc2", "kc3"]})
    upgrade(nodes(), "26.8.4")
    assert.eq(done, [])

def test_upgrade_to_a_minor_release_stops_all_first(ctx):
    done = world(have = {n: "26.7.5" for n in ["kc1", "kc2", "kc3"]})
    assert.fails(lambda: upgrade(nodes(), "26.8.4"), "backup_taken")
    assert.eq(done, [])
    upgrade(nodes(), "26.8.4", backup_taken = True)
    assert.eq(sorted(done[:3]), [(n, "stopped") for n in ["kc1", "kc2", "kc3"]])
    assert.eq(done[3:], [x for n in ["kc1", "kc2", "kc3"] for x in replaced(n)[1:]])

def test_upgrade_goes_on_where_it_broke_off(ctx):
    done = world(out = ["kc1"], have = {"kc1": "26.8.4"}, left = ["kc1"])
    upgrade(nodes(), "26.8.4")
    assert.eq(done, replaced("kc1")[1:] + replaced("kc2") + replaced("kc3"))

def test_upgrade_starts_one_that_was_replaced(ctx):
    done = world(out = ["kc1"], have = {"kc1": "26.8.4"})
    upgrade(nodes(), "26.8.4")
    assert.eq(done, [("kc1", "started")] + replaced("kc2") + replaced("kc3"))

def test_upgrade_stops_at_one_that_fails(ctx):
    done = world(dies = ["kc1"])
    assert.fails(lambda: upgrade(nodes(), "26.8.4"), "no answer")
    assert.eq(done, replaced("kc1"))

def test_upgrade_refuses(ctx):
    done = world(out = ["kc2"])
    assert.fails(lambda: upgrade(nodes(), "26.8.4"), "kc2: no answer")
    assert.fails(lambda: upgrade(nodes(), "26.7.5"), "older than what is installed")
    assert.fails(lambda: upgrade([host("kc1")], "99.0.0", backup_taken = True), "give its sha256")
    assert.eq(done, [])

def test_upgrade_needs_an_installation(ctx):
    world(have = {"kc2": ""})
    assert.fails(lambda: upgrade(nodes(), "26.8.4"), "not installed on every host")

def test_uninstall(ctx):
    world()
    uninstall(nodes(1))
    gone = [c.args["path"] for c in mock.calls("file.absent")]
    assert.contains(gone, "/opt/keycloak/lib")
    for path in ["/opt/keycloak", "/opt/keycloak/data", "/etc/keycloak"]:
        assert.true(path not in gone)

def test_uninstall_with_the_data(ctx):
    world()
    assert.fails(lambda: uninstall(nodes(1), data = True), 'give confirm = "keycloak"')
    assert.eq(mock.calls("file.absent"), [])
    uninstall(nodes(1), data = True, confirm = "keycloak")
    gone = [c.args["path"] for c in mock.calls("file.absent")]
    assert.contains(gone, "/opt/keycloak")
    assert.contains(gone, "/etc/keycloak")

def test_uninstall_keeps_a_database_on_its_way(ctx):
    world(left = ["kc1"])
    assert.fails(lambda: uninstall(nodes()), "broke off on kc1")
    assert.eq(mock.calls("file.absent"), [])
