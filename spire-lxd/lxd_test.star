"""Tests of the module spire-lxd against mocked operations.

sidera course test spire-lxd
"""

load("//lxd-nodes/nodes.star", "read")
load("//spire-lxd/install.star", install = "main")
load("//spire-lxd/lxd.star", "MARK", "PLUGINS", "fingerprint", "forget", "groups_of", "identity", "identity_there", "key", "lxd_iid", "lxd_of", "reach", "uuids")
load("//spire-lxd/status.star", look = "main")
load("//spire-lxd/teardown.star", take_down = "main")

EXAMPLE = template.render(src = "spire-lxd/nodes.yaml")
API = "https://10.0.0.5:8443"
PIN = "abcd"
MINE = MARK % "shop"

def machines():
    """The host of the server, and those of the agents."""
    return host("s1", address = "10.0.0.1"), [host("a1", address = "10.0.0.2"), host("a2", address = "10.0.0.3")]

def vm(name, kind = "virtual-machine"):
    """A machine as LXD's API gives it."""
    return {"name": name, "type": kind, "config": {"volatile.uuid": "uuid-" + name}}

def lab(instances = [vm("s1"), vm("a1"), vm("a2")], groups = [], identities = [], seen = "sha256 Fingerprint=AB:CD\n", crt = "sha256 Fingerprint=EF:01\n"):
    """An LXD, and the hosts: seen is what the server's machine sees at LXD's address."""
    def query(c):
        path = c.args["path"]
        got = {
            "/1.0": {"environment": {"certificate_fingerprint": PIN}},
            "/1.0/instances?recursion=1": instances,
            "/1.0/auth/groups?recursion=1": groups,
            "/1.0/auth/identities/tls?recursion=1": identities,
        }.get(path)
        for i in identities:
            if path.endswith("/tls/" + i["name"]):
                got = i
        for g in groups:
            if path.endswith("/groups/" + g["name"]):
                got = g
        return {"returns": {"exists": got != None, "json": json.encode(got)}}

    def ask(c):
        script = c.args.get("script") or c.args.get("src")
        out = seen if "reach.sh" in script else crt if "fingerprint" in script else "PEM" if "cat" in script and crt else ""
        return {"returns": {"stdout": out, "exit_code": 0}}

    mock.op("lxd.connect")
    mock.op("lxd.query", answer = query)
    mock.op("lxd.object")
    mock.op("cmd.query", answer = ask)
    mock.op("facts.gather", returns = {"os": {"family": "debian", "id": "ubuntu", "version": "26.04", "name": "Ubuntu", "kernel": "Linux", "release": "7", "arch": "aarch64", "hostname": "h"}})
    for op in ["cmd.ensure", "file.directory", "file.download", "user.group", "user.user"]:
        mock.op(op)

def objects(state = "present"):
    """What was asked of LXD: by collection and name, the body."""
    return {(c.args["path"], c.args["name"]): json.decode(c.args.get("body") or "{}") for c in mock.calls("lxd.object") if (c.args.get("state") or "present") == state}

def test_the_example_is_right(ctx):
    spec = read(EXAMPLE)
    assert.eq([(n["name"], n["groups"]) for n in spec.nodes], [("spire-1", ["spire-server"]), ("web-1", []), ("web-2", [])])

def test_the_attestor(ctx):
    server, agents = machines()
    lab()
    node = lxd_iid(reach("shop"), server, agents, "example.org", api = API)
    assert.eq(node.ids, {"a1": "/spire/agent/lxd_iid/lxd/uuid-a1", "a2": "/spire/agent/lxd_iid/lxd/uuid-a2"})
    assert.eq(node.server["servers"], [{"lxd": [{
        "url": API, "client_cert_file": "/etc/spire/lxd/client.crt", "client_key_file": "/etc/spire/lxd/client.key",
        "server_cert_fingerprint": "sha256:abcd", "projects": ["shop"],
    }]}])
    assert.eq((node.server["policy"][0]["allow_privileged"], node.agents["a2"], node.after), (False, {"claim": [{"project": "shop"}]}, ["lxd-agent"]))
    assert.eq(node.selectors, ["lxd_iid:server:lxd", "lxd_iid:project:shop"])
    want = {"s1": "lxd-server-plugin", "a1": "lxd-agent-plugin", "a2": "lxd-agent-plugin"}
    assert.eq({c.host: c.args["sha256"] for c in mock.calls("file.download")}, {h: PLUGINS["0.4.3"][want[h]]["arm64"] for h in want})
    # the server's own machine has no agent: nobody may read its files
    assert.true("/instances/s1?" not in json.encode(objects().values()))

def test_the_identity(ctx):
    server, _ = machines()
    lab(groups = [{"name": "spire-example.org-2", "description": MINE}, {"name": "admins", "description": ""}])
    identity(reach("shop"), "example.org", ["a1"], key(server, "example.org"))
    out = objects()
    assert.eq(out[("auth/identities/tls", "spire-example.org")], {"groups": ["spire-example.org"]})
    assert.eq(out[("auth/groups", "spire-example.org")], {"description": MINE, "permissions": [
        {"entity_type": "project", "url": "/1.0/projects/shop", "entitlement": "can_view"},
        {"entity_type": "project", "url": "/1.0/projects/shop", "entitlement": "can_view_instances"},
        {"entity_type": "instance", "url": "/1.0/instances/a1?project=shop", "entitlement": "can_access_files"},
    ]})
    # the second group was for machines that are gone; that of somebody else stays
    assert.eq(objects("absent").keys(), [("auth/groups", "spire-example.org-2")])

def test_what_is_of_somebody_else(ctx):
    server, _ = machines()
    lab(groups = [{"name": "spire-example.org", "description": "mine"}])
    k = key(server, "example.org")
    assert.fails(lambda: identity(reach("shop"), "example.org", ["a1"], k), "did not make for the project shop")
    lab(identities = [{"name": "spire-example.org", "id": "9999", "groups": []}])
    assert.fails(lambda: identity(reach("shop"), "example.org", ["a1"], k), "an identity spire-example.org of another machine")
    assert.eq(mock.calls("lxd.object"), [])

def test_groups_are_split(ctx):
    names = ["m%d" % (100 + i) for i in range(181)]
    out = groups_of("example.org", "shop", names)
    assert.eq({g: len(out[g]) for g in out}, {"spire-example.org": 92, "spire-example.org-2": 92, "spire-example.org-3": 3})
    for g in out:
        assert.eq(out[g][0]["entitlement"], "can_view")
    urls = [r["url"] for g in out for r in out[g] if r["entity_type"] == "instance"]
    assert.eq(urls, ["/1.0/instances/%s?project=shop" % n for n in names])

def test_identity_of_somebody_else(ctx):
    server, _ = machines()
    lab()
    k = key(server, "example.org")
    try_it = lambda: identity_there(reach("shop"), "example.org", ["a1"], k)
    for want in ["lxc auth group create spire-example.org\n", "permission add spire-example.org project shop can_view\n", "instance a1 can_access_files project=shop\n", "tls/spire-example.org client.crt --group spire-example.org\nPEM"]:
        assert.fails(try_it, want)
    rights = groups_of("example.org", "shop", ["a1"])["spire-example.org"]
    # the groups may have other names
    lab(identities = [{"name": "x", "id": "ef01", "groups": ["g"]}], groups = [{"name": "g", "description": "", "permissions": rights}])
    try_it()
    lab(identities = [{"name": "x", "id": "ef01", "groups": ["g"]}], groups = [{"name": "g", "description": "", "permissions": rights[:2]}])
    assert.fails(try_it, "can_access_files")
    assert.eq(mock.calls("lxd.object"), [])

def test_the_address(ctx):
    server, _ = machines()
    lab()
    lx = reach("shop")
    assert.eq(fingerprint(lx, server, "https://10.0.0.5"), PIN)
    assert.eq([c.args["args"] for c in mock.calls("cmd.query")], [["10.0.0.5:8443"]])
    for bad in ["10.0.0.5:8443", "http://10.0.0.5", "https://", "https://10.0.0.5:8443/1.0"]:
        assert.fails(lambda: fingerprint(lx, server, bad), "want https://HOST:PORT")
    lab(seen = "")
    assert.fails(lambda: fingerprint(lx, server, API), "s1 does not reach LXD at 10.0.0.5:8443")
    lab(seen = "sha256 Fingerprint=99:99\n")
    assert.fails(lambda: fingerprint(lx, server, API), "and that of LXD is abcd")

def test_refusals_come_first(ctx):
    server, agents = machines()
    lab(instances = [vm("s1"), vm("a1")])
    make = lambda **kw: lxd_iid(reach("shop"), server, agents, "example.org", **dict({"api": API}, **kw))
    assert.fails(make, "has no machine a2")
    lab(instances = [vm("s1"), vm("a1"), vm("a2", "container")])
    assert.fails(make, "a2 is a container")
    assert.fails(lambda: make(plugin_version = "9"), "this module knows 0.4.3")
    assert.fails(lambda: make(server_id = "a/b"), "server_id")
    for op in ["lxd.object", "cmd.ensure", "file.directory", "file.download"]:
        assert.eq(mock.calls(op), [], op)

def test_forget(ctx):
    mine = {"name": "spire-example.org", "description": MINE}
    identities = [{"name": "spire-example.org", "groups": ["spire-example.org"]}, {"name": "ann", "groups": ["spire-example.org"]}, {"name": "spire-other", "groups": ["o"]}]
    lab(groups = [mine, {"name": "o", "description": MARK % "other"}], identities = identities)
    forget(reach("shop"))
    assert.eq(objects("absent").keys(), [("auth/identities/tls", "spire-example.org"), ("auth/groups", "spire-example.org")])
    lab()
    before = len(mock.calls("lxd.object"))
    forget(reach("shop"))
    assert.eq(len(mock.calls("lxd.object")), before)

def test_lxd_of(ctx):
    conf = {"plugins": {"NodeAttestor": [{"lxd_iid": {"plugin_data": {"servers": [{"far": [{"projects": ["shop"]}]}]}}}]}}
    assert.eq((lxd_of(conf).server_id, lxd_of(conf).project, lxd_of({}).project), ("far", "shop", ""))

def params_of(**p):
    return struct(params = struct(**dict({
        "nodes": "nodes.yaml", "hosts": "", "project": "", "server": "spire-server", "url": API, "tls": "secrets/lxd", "api": "", "trust_domain": "example.org",
        "version": "1.16.1", "plugin_version": "0.4.3", "server_id": "lxd", "entries": "", "identity": True, "issuer": "", "discovery": "", "workers": "",
    }, **p)), fleet = struct(select = lambda s: machines()[1]))

def test_install_looks_before_it_makes(ctx):
    text = EXAMPLE.replace("spire-server]", "other]")
    mock.op("local.read", answer = lambda c: {"returns": {"content": EXAMPLE if c.args["src"] == "nodes.yaml" else text}})
    lab()
    for p, want in [
        ({"url": ""}, "give url or api"),
        ({"trust_domain": "A"}, "trust_domain"),
        ({"issuer": "https://spire.example.org:8443"}, "give issuer and discovery together"),
        ({"issuer": "https://spire.example.org:8443", "discovery": "nobody"}, "want the name of a machine with an agent"),
        ({"workers": "nobody"}, "want a group of machines with an agent, and nobody is not"),
        ({"workers": "spire-server"}, "want a group of machines with an agent, and spire-server is not"),
        ({"nodes": "other.yaml"}, "want one machine in the group spire-server"),
        ({"hosts": "all"}, "give their LXD project"),
        ({"hosts": "all", "project": "shop"}, "want one machine in the group spire-server"),
    ]:
        assert.fails(lambda: install(params_of(**p)), want)
    assert.eq(mock.calls("lxd.query"), [])

def test_status(ctx):
    lab()
    conf = {"server": {"trust_domain": "example.org"}, "plugins": {"NodeAttestor": [{"lxd_iid": {"plugin_data": {"servers": [{"far": [{"projects": ["shop"]}]}]}}}]}}
    agent = {"id": {"path": "/spire/agent/lxd_iid/far/uuid-a1"}, "x509svid_expires_at": "99", "selectors": [{"type": "lxd_iid", "value": "server:far"}]}

    def ask(c):
        src = c.args.get("src") or ""
        out = "1.16.1" if "installed.sh" in src else json.encode({"agents": [agent]}) if "api.sh" in src else json.encode(conf)
        return {"returns": {"stdout": out, "exit_code": 0}}

    mock.op("cmd.query", answer = ask)
    server, agents = machines()
    p = struct(server = "one", agents = "others", url = "", tls = "")
    out = look(struct(params = p, fleet = struct(select = lambda s: [server] if s == "one" else agents)))
    ok = {"version": "1.16.1", "ready": True}
    assert.eq((out["trust_domain"], out["server"]), ("example.org", ok))
    assert.eq(out["agents"]["a1"], dict(ok, id = "spiffe://example.org/spire/agent/lxd_iid/far/uuid-a1", attested = True, selectors = ["lxd_iid:server:far"], expires = 99, banned = False))
    assert.eq(out["agents"]["a2"], dict(ok, id = "spiffe://example.org/spire/agent/lxd_iid/far/uuid-a2", attested = False))

def test_teardown_wants_the_name(ctx):
    mock.op("local.read", returns = {"content": EXAMPLE})
    p = struct(nodes = "nodes.yaml", project = "shop", url = "", tls = "", identity = True)
    assert.fails(lambda: take_down(struct(params = p)), "is about the project spire, not shop: nothing deleted")
