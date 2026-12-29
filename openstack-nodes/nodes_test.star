"""Tests of openstack-nodes/nodes.star against a mocked OpenStack.

sidera course test openstack-nodes
"""

load("//openstack-nodes/nodes.star", "DISKS", "HEADER", "OWNER", "check", "connect", "fleet", "machines", "power", "read", "ready", "remove", "setup", "states", "unset")
load("//openstack-nodes/power.star", power_course = "main")
load("//openstack-nodes/teardown.star", take_down = "main")

KEY = "ssh-ed25519 AAAAC3Nz admin@example.org"
HOST_KEY = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEbK4FUi6QfLPJnMBMDQHjEGpi0RCn1gs2rMl9JDK+Uw"
FILE = "openstack-nodes/testdata/shop.yaml"
TEXT = template.render(src = FILE)

def cloud(there = {}, disk = 3, init = 0):
    """An OpenStack with the objects there, by kind; disk and init are what the scripts answer."""
    def ssh(c):
        rc = disk if c.args["src"] else (init if "cloud-init" in c.args["script"] else 0)
        return {"returns": {"exit_code": rc, "stdout": "", "stderr": ""}}

    one = {"exists": True, "id": "id", "address": "203.0.113.9", "json": "{}"}
    mock.op("openstack.connect")
    mock.op("openstack.list", answer = lambda c: {"returns": {"count": 0, "json": json.encode(there.get(c.args["kind"], []))}})
    mock.op("openstack.info", answer = lambda c: {"returns": dict(one, id = "id-of-" + c.args["name"])})
    mock.op("openstack.server", changed = True, returns = {"exists": True, "id": "id", "address": "10.20.0.7", "addresses": {}, "host_keys": HOST_KEY, "json": "{}"})
    for op in ["network", "subnet", "router", "security_group", "port", "volume", "floating_ip"]:
        mock.op("openstack." + op, returns = one)
    mock.op("cmd.query", answer = ssh)
    mock.op("cmd.sh")

def files(**there):
    """The files of the project: nodes.yaml and what is given."""
    have = dict({"nodes.yaml": TEXT}, **there)
    mock.op("local.read", answer = lambda c: {"returns": {"content": have[c.args["src"]]}})
    mock.op("local.write", changed = True)
    mock.op("local.ssh_key", changed = True, returns = {"path": "secrets/ssh", "public_key": KEY})
    return lambda f: have[f] if f in have else fail("no such file")

def mine(name, **more):
    """An object with the mark of the file."""
    return dict({"id": "id-" + name, "name": name, "status": "ACTIVE", "tags": ["sidera:" + OWNER + "shop"], "metadata": {}}, **more)

def args(op):
    return [c.args for c in mock.calls("openstack." + op)]

def test_file(ctx):
    spec = read(TEXT)
    web, db = spec.nodes
    assert.eq((spec.project, spec.network["name"], spec.ssh_from), ("shop", "shop", ["192.0.2.0/24"]))
    assert.eq((web["image"], web["user"], web["become"], web["packages"], web["disk"]), ("debian-13", "deploy", "sudo", ["curl"], None))
    assert.eq((db["image"], db["vars"], db["floating"]), ("rocky-9", {"env": "prod", "role": "primary"}, False))
    assert.eq(web["vars"], {"env": "prod"})

def test_errors_of_the_file(ctx):
    base = yaml.decode(TEXT)

    def file(**f):
        return dict(base, **f)

    def node(**f):
        return file(nodes = [dict({"name": "a"}, **f)])

    def cloud_of(**f):
        return file(cloud = dict(base["cloud"], **f))

    for data, want in [
        ([], "want fields"),
        (file(net = 1), "unknown field \"net\""),
        (file(project = "a b"), "project"),
        (file(project = "p" * 35), "at most 34"),
        (cloud_of(auth_url = "keystone"), "auth_url"),
        (cloud_of(credential_secret = "S3cret"), "never the secret itself"),
        (cloud_of(interface = "admin"), "public or internal"),
        (cloud_of(ca_cert = "/etc/ca.crt"), "a file of the project"),
        (cloud_of(password = "x"), "unknown field \"password\""),
        (file(cloud = {}), "auth_url"),
        (file(network = {"subnet": "10.0.0.0"}), "want an IPv4 network"),
        (file(network = {"subnet": "10.0.0.0/30"}), "want an IPv4 network"),
        (file(network = {"name": "n", "dns": ["192.0.2.1"]}), "needs subnet"),
        (file(network = {"subnet": "10.0.0.0/24", "dns": ["ns1"]}), "IPv4 addresses"),
        (file(ssh_from = []), "ssh_from"),
        (file(ssh_from = ["anywhere"]), "ssh_from"),
        (file(jump = "a b"), "jump"),
        (file(nodes = []), "want a list of servers"),
        (file(defaults = {"address": "10.20.0.3"}), "unknown field \"address\""),
        (file(defaults = {}, nodes = [{"name": "a", "image": "i"}]), "a: flavor None"),
        (node(address = "10.21.0.3"), "is not in 10.20.0.0/24"),
        (node(address = "web"), "want an IPv4 address"),
        (node(floating = "yes"), "true or false"),
        (node(disk = "500MiB"), "disk"),
        (node(disks = [{"name": "d", "size": "500MiB"}]), "size"),
        (node(user = "root"), "not root"),
        (node(zone = ""), "zone"),
        (node(security_groups = [1]), "security_groups"),
        (file(network = {"name": "n"}, nodes = [{"name": "a", "floating": True}]), "needs external"),
        (file(nodes = [{"name": "a"}, {"name": "A"}]), "two nodes"),
        (file(nodes = [{"name": "a", "address": "10.20.0.3"}, {"name": "b", "address": "10.20.0.3"}]), "is also of a"),
    ]:
        assert.fails(lambda: check(data), want)

def test_first_run(ctx):
    cloud()
    spec = read(TEXT)
    made = machines(connect(spec), spec, key = KEY)
    assert.eq([s["cidr"] for s in args("subnet")], ["10.20.0.0/24"])
    assert.eq([(r["external_network"], r["subnets"]) for r in args("router")], [("public", ["shop"])])
    rules = args("security_group")[0]["rules"]
    assert.eq([(r.protocol, r.remote) for r in rules], [("tcp", "192.0.2.0/24"), ("any", "shop")])
    assert.eq(rules[0].ports, "22")
    ports = {p["name"]: p for p in args("port")}
    assert.eq((ports["web-01"]["addresses"], ports["web-01"]["security_groups"]), (["10.20.0.11"], ["shop", "https"]))
    assert.eq((ports["db-01"]["addresses"], ports["db-01"]["security_groups"]), (None, ["shop"]))
    assert.eq(sorted([(v["name"], v["size"]) for v in args("volume")]), [("db-01-data", 100), ("db-01-spare", 1024)])
    servers = {s["name"]: s for s in args("server")}
    db = servers["db-01"]
    assert.eq((db["ports"], db["volumes"], db["root_volume"].size, db["wait"]), (["db-01"], ["db-01-data", "db-01-spare"], 40, "ssh_keys"))
    assert.eq(db["metadata"], {"sidera_user": "deploy", "sidera_groups": "db", DISKS: "data,spare"})
    assert.eq(servers["web-01"]["root_volume"], None)
    first = yaml.decode(db["user_data"])
    assert.eq((first["users"][0]["ssh_authorized_keys"], first["packages"][-1]), ([KEY], "curl"))
    assert.eq([(f["name"], f["port"]) for f in args("floating_ip")], [("web-01", "web-01")])
    assert.eq([(m["name"], m["address"], m["host_key"]) for m in made], [("web-01", "203.0.113.9", HOST_KEY), ("db-01", "10.20.0.7", HOST_KEY)])

def test_network_that_is_there(ctx):
    cloud()
    spec = check(dict(yaml.decode(TEXT), network = {"name": "net"}, nodes = [{"name": "a", "keys": [KEY]}]))
    machines(connect(spec), spec)
    for op in ["network", "subnet", "router"]:
        assert.eq(args(op), [])
    assert.eq(args("port")[0]["network"], "net")

def test_refused_before_anything_is_made(ctx):
    cloud(there = {"server": [mine("db-01", metadata = {DISKS: "data,logs"})]})
    spec = read(TEXT)
    os = connect(spec)
    assert.fails(lambda: machines(os, spec), "web-01: no public key")
    assert.fails(lambda: machines(os, spec, key = "x"), "OpenSSH public key")
    assert.fails(lambda: machines(os, spec, key = KEY, parallel = 0), "parallel")
    assert.fails(lambda: machines(os, spec, key = KEY), "db-01: disks: logs left the file")
    assert.eq(args("security_group") + args("server"), [])

def test_another_address(ctx):
    cloud(there = {"port": [mine("web-01", fixed_ips = [{"ip_address": "10.20.0.99"}]), mine("db-01", fixed_ips = [{"ip_address": "10.20.0.7"}])]})
    spec = read(TEXT)
    os = connect(spec)
    # db-01 asks for no address, so the one that it has is right
    assert.fails(lambda: machines(os, spec, key = KEY), "web-01: address: it is 10.20.0.99, not 10.20.0.11")
    assert.eq(args("security_group") + args("server"), [])

def test_ready(ctx):
    cloud()
    spec = read(TEXT)
    os = connect(spec)
    h = host("db-01", address = "10.20.0.7")
    ready(os, spec, h)

    # only the disk with a directory, and by the ID of its volume
    want = [["apply", "data", "id-of-db-01-data", "/var/lib/pgsql", "xfs"]]
    assert.eq([c.args["args"] for c in mock.calls("cmd.sh")], want)

def test_ready_again(ctx):
    cloud(disk = 0)
    spec = read(TEXT)
    ready(connect(spec), spec, host("db-01", address = "10.20.0.7"))
    assert.eq(mock.calls("cmd.sh"), [])

def test_cloud_init_that_failed(ctx):
    cloud(init = 1)
    spec = read(TEXT)
    h = host("db-01", address = "10.20.0.7")
    assert.fails(lambda: ready(connect(spec), spec, h), "cloud-init failed")

def test_setup(ctx):
    cloud()
    hosts = setup(ctx.fleet, files(), nodes = "nodes.yaml")
    assert.eq(hosts.names(), ["web-01", "db-01"])
    text = [c.args["content"] for c in mock.calls("local.write") if c.args["dest"] == "fleet.star"][0]
    assert.true(text.startswith(HEADER + "# The servers of the project shop.\n"))
    for want in ["group(\"web\")", "address = \"203.0.113.9\"", HOST_KEY, "ssh_key = secret(\"file:secrets/ssh\")"]:
        assert.true(want in text, want)

def test_setup_with_another_key(ctx):
    cloud()
    reader = files(**{"ops.pub": KEY})
    setup(ctx.fleet, reader, nodes = "nodes.yaml", key = "ops.pub", fleet_file = "")
    assert.eq(mock.calls("local.ssh_key") + mock.calls("local.write"), [])

def test_setup_keeps_other_files(ctx):
    cloud()
    reader = files(**{"fleet.star": "host(\"mine\")\n"})
    assert.fails(lambda: setup(ctx.fleet, reader, nodes = "nodes.yaml"), "this module did not write it")
    assert.eq(args("server"), [])

def test_remove(ctx):
    cloud(there = {"volume": [mine("db-01-data"), mine("db-02-data")]})
    spec = read(TEXT)
    os = connect(spec)
    remove(os, spec, ["db-01"])
    assert.eq([(s["name"], s["state"]) for s in args("server")], [("db-01", "absent")])
    assert.eq(args("volume"), [])
    remove(os, spec, ["db-01"], volumes = True)
    assert.eq([(v["name"], v["state"]) for v in args("volume")], [("id-db-01-data", "absent")])

def test_remove_keeps_what_was_written(ctx):
    disk = {DISKS: "data"}
    cloud(there = {"server": [mine("db-01", metadata = disk, status = "PAUSED"), mine("db-02", metadata = disk, status = "ERROR"), mine("web-01")]})
    spec = read(TEXT)
    os = connect(spec)

    # only a server that runs and has disks that stay is shut down first
    remove(os, spec, ["db-01"])
    remove(os, spec, ["db-02", "web-01"])
    remove(os, spec, ["db-01"], volumes = True)
    want = [("db-01", "stopped"), ("db-01", "absent"), ("db-02", "absent"), ("web-01", "absent"), ("db-01", "absent")]
    got = [(s["name"], s["state"]) for s in args("server")]
    assert.eq(got[:2] + sorted(got[2:4]) + got[4:], want)

def test_teardown(ctx):
    theirs = mine("other", tags = [], metadata = {"sidera_owner": "openstack-nodes-else"})
    by_metadata = lambda name: mine(name, tags = None, metadata = {"sidera_owner": OWNER + "shop"})
    cloud(there = {
        "server": [by_metadata("old"), theirs],
        "volume": [by_metadata("old-data"), theirs],
        "network": [mine("shop"), theirs],
        "router": [mine("shop")],
        "security_group": [mine("shop"), theirs],
        "port": [mine("left")],
    })
    files(**{"fleet.star": HEADER + "# The servers of the project shop.\n\nhost(\"old\")\n"})
    wrong = struct(params = struct(nodes = "nodes.yaml", project = "sho", fleet = ""))
    assert.fails(lambda: take_down(wrong), "nothing deleted")
    assert.eq(args("server"), [])
    take_down(struct(params = struct(nodes = "nodes.yaml", project = "shop", fleet = "fleet.star")))
    assert.eq([s["name"] for s in args("server")], ["old"])
    for op, want in [("volume", "id-old-data"), ("network", "id-shop"), ("router", "id-shop"), ("security_group", "id-shop")]:
        # once or twice: the mocked cloud still lists what was deleted
        assert.eq(sorted({(o["name"], o["state"]): True for o in args(op)}), [(want, "absent")])
    assert.true("id-left" in [o["name"] for o in args("port")])
    assert.eq([c.args["content"] for c in mock.calls("local.write")], [HEADER])

def test_unset_leaves_others(ctx):
    spec = read(TEXT)
    assert.eq(unset(spec, files()), False)
    assert.eq(unset(spec, files(**{"fleet.star": HEADER + "# The servers of the project else.\n"})), False)
    assert.eq(mock.calls("local.write"), [])

def test_states_and_power(ctx):
    cloud(there = {"server": [mine("web-01"), mine("x", tags = [])]})
    spec = read(TEXT)
    os = connect(spec)
    assert.eq(states(os, spec), {"web-01": "ACTIVE"})
    assert.true(power(os, spec, "web-01", "stopped"))
    assert.eq([(s["name"], s["state"], s["image"]) for s in args("server")], [("web-01", "stopped", None)])
    assert.fails(lambda: power(os, spec, "x", "running"), "no server of the project shop: it has web-01")
    assert.fails(lambda: power(os, spec, "web-01", "absent"), "want running, stopped, off, paused or shelved")

def test_power_course(ctx):
    cloud(there = {"server": [mine("web-01")]})
    files()
    for state, want in [("restarted", ["stopped", "running"]), ("off", ["off"]), ("paused", ["paused"]), ("shelved", ["shelved"]), ("running", ["running"])]:
        before = len(args("server"))
        assert.eq(power_course(struct(params = struct(nodes = "nodes.yaml", node = "web-01", state = state))), {"web-01": "ACTIVE"})
        assert.eq([s["state"] for s in args("server")[before:]], want)

def test_jump(ctx):
    cloud()
    spec = check(dict(yaml.decode(TEXT), jump = "bastion"))
    made = machines(connect(spec), spec, key = KEY)
    assert.eq([m["jump"] for m in made], ["bastion", "bastion"])
    assert.true(", jump = \"bastion\"" in fleet(made))

def test_fleet_without_a_project(ctx):
    assert.eq(fleet([]), HEADER + "\n")
