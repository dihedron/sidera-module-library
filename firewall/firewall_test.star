"""Tests of firewall/firewall.star against mocked operations.

sidera course test firewall
"""

load("//firewall/firewall.star", "closed", "no_rules", "opened", "rules")

def world(client = "10.1.2.3", port = 22, others = [], changed = False):
    """A host: where sidera comes from and to which port, what else filters, and whether
    anything differs, the rules that it has loaded included."""
    def query(c):
        if c.args.get("src") == "firewall/scripts/others.sh":
            return {"returns": {"stdout": "".join([o + "\n" for o in others])}}
        if c.args.get("src") == "firewall/scripts/loaded.sh":
            return {"returns": {"stdout": "" if changed else "yes\n"}}
        return {"returns": {"stdout": "%s 50000 10.1.2.4 %d" % (client, port) if client else ""}}

    mock.op("cmd.query", answer = query)
    for op in ["cmd.ensure", "file.content", "file.copy", "pkg.package"]:
        mock.op(op, changed = changed)
    mock.op("cmd.sh", changed = True)

def a():
    return host("a", address = "10.1.2.4")

def scripts():
    """The scripts that ran if needed, with their arguments."""
    return [(c.args["src"], c.args.get("args") or []) for c in mock.calls("cmd.ensure")]

def accepted():
    """The rules of the list in the file that was written last."""
    data = mock.calls("file.content")[-1].args["data"]
    return [l.strip() for l in data.split("\n") if " dport " in l and "546" not in l]

SSH = {"port": 22}

def test_opened(ctx):
    world(changed = True)
    assert.true(opened(a(), 5432, "10.0.0.0/24"))
    opened(a(), "8000-8010", protocol = "udp", zone = "internal")
    opened(a(), 443, "192.0.2.7/32")
    opened(a(), "443", "fd00::/8")
    assert.eq([args for src, args in scripts()], [
        ["present", "5432", "tcp", "10.0.0.0/24", ""],
        ["present", "8000-8010", "udp", "", "internal"],
        ["present", "443", "tcp", "192.0.2.7", ""],
        ["present", "443", "tcp", "fd00::/8", ""],
    ])
    # letting something in never locks anybody out
    assert.eq(mock.calls("cmd.query"), [])

def test_closed(ctx):
    world()
    assert.true(not closed(a(), 5432, "10.0.0.0/24"))
    closed(a(), 22, "10.9.0.0/16")
    closed(a(), 22, protocol = "udp")
    assert.eq(len(scripts()), 3)
    for port, source in [(22, ""), ("20-30", ""), (22, "10.0.0.0/8"), (22, "10.1.2.3")]:
        assert.fails(lambda: closed(a(), port, source), "could lock sidera out")
    assert.eq(len(scripts()), 3)

def test_values(ctx):
    world()
    for given, message in [
        ({"port": 0}, "port"),
        ({"port": 65536}, "port"),
        ({"port": "10-5"}, "port"),
        ({"port": "22 accept"}, "port"),
        ({"port": "22\n"}, "port"),
        ({"port": -1}, "port"),
        ({"port": True}, "port"),
        ({"port": 1, "protocol": "icmp"}, "tcp or udp"),
        ({"port": 1, "zone": "a b"}, "zone"),
    ]:
        assert.fails(lambda: opened(a(), **given), message)
    for source in ["10.0.0.0/33", "10.0.0.1/24", "10.0.0", "10.0.0.256", "010.0.0.1", "10.0.0.0/", "10.0.0.0/8 accept", "example.com", "fd00::1/8", "::1::", "1:2:3", "fd00::/129", "1:2:3:4:5:6:7:8:9", ":::", "fd00::10000", "1:2:3:4:5:6:7::8"]:
        assert.fails(lambda: opened(a(), 1, source), "not a network")
    assert.eq(scripts(), [])

def test_rules(ctx):
    world(changed = True)
    assert.true(rules(a(), [{"port": 22, "source": "10.0.0.0/8"}, {"port": 443}, {"port": "8000-8010", "protocol": "udp", "source": "fd00::/8"}]))
    assert.eq(accepted(), [
        "ip saddr 10.0.0.0/8 tcp dport 22 accept",
        "tcp dport 443 accept",
        "ip6 saddr fd00::/8 udp dport 8000-8010 accept",
    ])
    c = mock.calls("file.content")[0]
    assert.contains(c.args["data"], "policy drop;")
    assert.eq(c.args["validate"], ["nft", "-c", "-f", "{}"])
    src, args = scripts()[0]
    assert.eq(src, "firewall/scripts/load.sh")
    assert.contains(c.args["data"], "chain version_%s {" % args[0])
    # they are tried first, and only when they differ
    assert.eq([c.args["src"] for c in mock.calls("cmd.sh")], ["firewall/scripts/try.sh"])
    world()
    assert.true(not rules(a(), [SSH]))
    assert.eq(len(mock.calls("cmd.sh")), 1)

def test_versions(ctx):
    world()
    for accept in [[SSH], [SSH], [SSH, {"port": 80}]]:
        assert.true(not rules(a(), accept))
    one, again, other = [args[0] for src, args in scripts()]
    assert.eq(one, again)
    assert.ne(one, other)

def test_a_way_back(ctx):
    for i, (client, port, accept) in enumerate([
        ("10.1.2.3", 22, [{"port": 22, "source": "10.1.2.3"}]),
        ("10.1.2.3", 22, [{"port": 80}, {"port": "20-30", "source": "10.1.0.0/16"}]),
        ("10.1.2.3", 2222, [{"port": 2222, "source": "0.0.0.0/0"}]),
        ("fd00::1:2", 22, [{"port": 22, "source": "fd00::/64"}]),
        ("fe80::1%eth0", 22, [{"port": 22, "source": "fe80::/10"}]),
    ]):
        world(client = client, port = port)
        rules(a(), accept)
        assert.eq(len(scripts()), i + 1)

def test_no_way_back(ctx):
    for client, port, accept in [
        ("10.1.2.3", 22, []),
        ("10.1.2.3", 22, [{"port": 443}]),
        ("10.1.2.3", 22, [{"port": 22, "protocol": "udp"}]),
        ("10.1.2.3", 22, [{"port": 22, "source": "10.2.0.0/16"}]),
        ("10.1.2.3", 22, [{"port": 22, "source": "::/0"}]),
        ("10.1.2.3", 2222, [SSH]),
        ("fd00::1", 22, [{"port": 22, "source": "0.0.0.0/0"}]),
        ("fd00:0:0:1::1", 22, [{"port": 22, "source": "fd00::/64"}]),
    ]:
        world(client = client, port = port)
        assert.fails(lambda: rules(a(), accept), "lock sidera out")
        assert.eq(mock.calls("pkg.package") + mock.calls("file.content") + mock.calls("cmd.ensure"), [])
    world(client = "")
    assert.fails(lambda: rules(a(), [SSH]), "does not say")

def test_unknown_keys(ctx):
    world()
    for accept in [{"ports": 22}, {"port": 22, "from": "10.0.0.0/8"}, {"source": "10.0.0.0/8"}]:
        assert.fails(lambda: rules(a(), [accept]), "must have a port")

def test_beside_others(ctx):
    world(others = ["ufw"])
    assert.fails(lambda: rules(a(), [SSH]), "ufw runs")
    assert.eq(mock.calls("file.content"), [])
    assert.true(rules(a(), [SSH], replace = True))
    assert.eq([c.args["args"] for c in mock.calls("cmd.sh")], [["ufw"]])
    world(others = ["firewalld", "table inet mine"])
    assert.fails(lambda: rules(a(), [SSH], replace = True), "table inet mine")
    # only the run with ufw wrote anything
    assert.eq(len(mock.calls("file.content")), 1)

def test_containers(ctx):
    world(others = ["container shop 0.0.0.0:8080->80/tcp"])
    assert.fails(lambda: rules(a(), [SSH], replace = True), "publish: shop 0.0.0.0:8080->80/tcp")
    assert.eq(mock.calls("file.content"), [])
    assert.true(not rules(a(), [SSH], published = True))
    assert.eq(mock.calls("cmd.sh"), [])

def test_no_rules(ctx):
    world(changed = True)
    assert.true(no_rules(a()))
    assert.eq(scripts(), [("firewall/scripts/remove.sh", [])])
