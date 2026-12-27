"""Tests of openldap/ops.star against a mocked directory."""

load("//openldap/ops.star", "rejoin", "status", "stop", "uninstall", "upgrade")

DOMAIN = "example.org"

def nodes(n = 3):
    return [host("ldap%d" % i, address = "10.0.0.%d" % i) for i in range(1, n + 1)]

def csn(server, time):
    return "2026122720000%d.000000Z#000000#00%d#000000\n" % (time, server)

def world(out = [], behind = [], newer = [], outdated = [], dies = []):
    """Three hosts, of which those in out are stopped, and those in behind lack the
    last change of the second. A newer package waits for those in newer; those in
    outdated run a program that is replaced already; those in dies do not start."""
    now = {h.name: h.name not in out for h in nodes()}

    def service(c):
        if c.args["name"] == "iam-openldap":
            now[c.host] = c.args["state"] == "started" and c.host not in dies
        return {"changed": True, "returns": {"active": True}}

    def restart(c):
        now[c.host] = c.host not in dies
        return {"changed": True}

    def query(c):
        src = c.args["src"]
        if src == "openldap/scripts/outdated.sh":
            return {"returns": {"stdout": "outdated\n" if c.host in outdated else ""}}
        if src == "openldap/scripts/version.sh":
            return {"returns": {"stdout": "2.6.10\n"}}
        if not now[c.host]:
            return {"fails": "exit_status", "message": "no answer"}
        return {"returns": {"stdout": csn(1, 1) + csn(2, 1 if c.host in behind else 2) if src else ""}}

    system = {"family": "debian", "id": "debian", "version": "13", "name": "Debian 13", "kernel": "Linux", "release": "6", "arch": "x86_64", "hostname": "h"}
    mock.op("facts.gather", returns = {"os": system})
    mock.op("cmd.query", answer = query)
    mock.op("service.service", answer = service)
    mock.op("service.restart", answer = restart)
    mock.op("pkg.package", answer = lambda c: {"changed": c.host in newer})
    mock.op("file.stat", returns = {"exists": True})
    for op in ["cmd.sh", "file.absent"]:
        mock.op(op)

def services():
    return [(c.host, c.args["state"], c.args["enabled"]) for c in mock.calls("service.service") if c.args["name"] == "iam-openldap"]

def restarts():
    return [c.host for c in mock.calls("service.restart")]

def test_status(ctx):
    world(out = ["ldap1"], behind = ["ldap3"])
    assert.eq(status(nodes(), DOMAIN), {"members": {"ldap1": "no answer", "ldap2": "serves", "ldap3": "behind"}})

def test_a_host_that_gets_it_a_moment_later_is_not_behind(ctx):
    world()
    asked = {}

    def query(c):
        asked[c.host] = asked.get(c.host, 0) + (1 if c.args["src"] else 0)
        late = c.host == "ldap3" and asked[c.host] < 3
        return {"returns": {"stdout": csn(1, 1 if late else 2) if c.args["src"] else ""}}

    mock.op("cmd.query", answer = query)
    assert.eq(status(nodes(), DOMAIN)["members"]["ldap3"], "serves")

def test_stop(ctx):
    world()
    assert.eq(stop(nodes(), DOMAIN, "ldap2")["members"]["ldap2"], "no answer")
    assert.eq(services(), [("ldap2", "stopped", False)])

def test_stop_refuses(ctx):
    world(out = ["ldap1"], behind = ["ldap3"])
    assert.fails(lambda: stop(nodes(), DOMAIN, "ldap2"), "without ldap2 nobody would serve with all the changes")
    assert.fails(lambda: stop(nodes(), DOMAIN, "ldap9"), "ldap9 is not a host of the directory")
    assert.eq(services(), [])
    # one that is out, or behind, can go
    stop(nodes(), DOMAIN, "ldap3")
    stop(nodes(), DOMAIN, "ldap1")

def test_rejoin(ctx):
    world(out = ["ldap1"])
    assert.eq(rejoin(nodes(), DOMAIN, "ldap1")["members"]["ldap1"], "serves")
    assert.eq(services(), [("ldap1", "started", True)])
    world(out = ["ldap1"], behind = ["ldap1"])
    assert.fails(lambda: rejoin(nodes(), DOMAIN, "ldap1"), "ldap1: behind")

def test_upgrade(ctx):
    world(newer = ["ldap1", "ldap3"], outdated = ["ldap2"])
    assert.eq(upgrade(nodes(), DOMAIN)["ldap1"], "2.6.10")
    assert.eq(restarts(), ["ldap1", "ldap2", "ldap3"])

def test_upgrade_with_nothing_newer(ctx):
    world()
    upgrade(nodes(), DOMAIN)
    assert.eq(restarts(), [])

def test_upgrade_stops_at_the_first_failure(ctx):
    world(newer = ["ldap1", "ldap2", "ldap3"], dies = ["ldap1"])
    assert.fails(lambda: upgrade(nodes(), DOMAIN), "ldap1: no answer")
    assert.eq([c.host for c in mock.calls("pkg.package")], ["ldap1"])

def test_upgrade_wants_all_of_them(ctx):
    world(behind = ["ldap3"], newer = ["ldap1"])
    assert.fails(lambda: upgrade(nodes(), DOMAIN), "ldap3: behind")
    assert.eq(mock.calls("pkg.package"), [])

def test_uninstall(ctx):
    world()
    assert.fails(lambda: uninstall(nodes(), DOMAIN, data = True), "the directory of example.org for good")
    assert.eq(mock.calls("pkg.package"), [])
    uninstall(nodes(), DOMAIN)
    assert.eq([(c.args["names"], c.args["state"]) for c in mock.calls("pkg.package")], [(["slapd"], "absent")] * 3)
    assert.eq({c.args["path"]: True for c in mock.calls("file.absent")}.keys(), ["/etc/systemd/system/iam-openldap.service"])

def test_uninstall_with_the_data(ctx):
    world()
    uninstall(nodes(), DOMAIN, data = True, confirm = DOMAIN)
    assert.eq([c.args["path"] for c in mock.calls("file.absent") if c.host == "ldap2"][1:], ["/var/lib/ldap/iam", "/etc/ldap/tls", "/etc/ldap/iam.conf"])
