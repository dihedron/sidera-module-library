"""Tests of lxd-nodes/nodes.star against a mocked LXD.

sidera course test lxd-nodes
"""

load("@op//local", "local")
load("//lxd-nodes/setup.star", "main")
load("//lxd-nodes/teardown.star", take_down = "main")
load("//lxd-nodes/nodes.star", "HEADER", "OWNER", "SEED", "check", "connect", "teardown", "fleet", "machines", "nodes", "power", "read", "remote", "remove", "setup", "states", "unset")

KEY = "ssh-ed25519 AAAAC3Nz admin@example.org"
HOST_KEY = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEbK4FUi6QfLPJnMBMDQHjEGpi0RCn1gs2rMl9JDK+Uw"
FILE = "lxd-nodes/testdata/shop.yaml"
TEXT = template.render(src = FILE)

def lxd_mock(instances = [], project = True, volumes = [], ran = {}, state = None, mark = "yes"):
    """An LXD with the instances; ran maps the first word of a script's call to its result."""
    def query(c):
        path = c.args["path"]
        got = {
            "/1.0/projects/shop": {"config": {OWNER: mark}} if project else None,
            "/1.0/networks/shopbr0": {"config": {OWNER: mark}} if project else None,
            "/1.0/instances?recursion=1": instances,
            "/1.0/networks/storage0": {"config": {"ipv4.address": "10.30.0.1/24"}},
            "/1.0/networks/lxdbr0": {"config": {"ipv4.address": "10.1.0.1/24"}},
            "/1.0/storage-pools/default": {},
            "/1.0/storage-pools": ["/1.0/storage-pools/fast"],
            "/1.0/storage-pools/fast/volumes/custom?recursion=1": volumes,
            "/1.0/storage-pools/fast/volumes/custom/db-01-data": {"config": {"size": "100GiB"}},
        }.get(path, state if path.endswith("/state") else None)
        return {"returns": {"exists": got != None, "json": json.encode(got)}}

    def instance(c):
        # as LXD: the volatile keys come with the creation
        config = {"volatile.%s.hwaddr" % d: "00:16:3e:00:00:0" + d[-1] for d in ["eth0", "eth1"]}
        config.update(c.args["config"] or {})
        return {"changed": True, "returns": {"exists": True, "json": json.encode({"config": config, "devices": c.args["devices"] or {}, "status": "Running"}), "ipv4": "", "addresses": {}}}

    def query_in(c):
        argv = c.args["argv"]
        what = argv[4] if "disk.sh" in argv else argv[0]
        return {"returns": ran.get(what, {"rc": 0, "stdout": HOST_KEY + "\n" if what == "cat" else "", "stderr": "", "truncated": False})}

    mock.op("lxd.connect")
    mock.op("lxd.query", answer = query)
    mock.op("lxd.instance", answer = instance)
    mock.op("lxd.exec_query", answer = query_in)
    mock.op("lxd.exec", returns = {"rc": 0, "stdout": "", "stderr": "", "truncated": False})
    for op in ["lxd.project", "lxd.storage_pool", "lxd.storage_volume", "lxd.network"]:
        mock.op(op)

def made(name, spec, status = "Running", drop = [], **config):
    """The instance that a first run of spec makes, as LXD gives it."""
    lxd_mock(project = False)
    machines(connect(spec), spec, key = KEY)
    c = [c for c in mock.calls("lxd.instance") if c.args["name"] == name and c.args["state"] == "running"][-1]
    out = {"name": name, "status": status, "devices": c.args["devices"], "config": dict(c.args["config"])}
    out["config"].update({"volatile.eth0.hwaddr": "00:16:3e:00:00:00", "volatile.eth1.hwaddr": "00:16:3e:00:00:01"})
    out["config"][OWNER] = "yes"
    out["config"].update(config)
    for d in drop:
        out["config"].pop(d)
    return out

def test_file(ctx):
    spec = read(TEXT)
    web, db = spec.nodes
    assert.eq((web["cpus"], web["memory"], web["user"], web["packages"]), (2, "2GiB", "deploy", ["curl"]))
    assert.eq((db["cpus"], db["image"], db["vars"]), (4, "images:rockylinux/9/cloud", {"env": "prod", "role": "primary"}))
    assert.eq(web["vars"], {"env": "prod"})
    small = check({"nodes": [{"name": "a", "image": "ubuntu:24.04", "disks": [{"name": "d", "size": "1GiB", "mount": "/srv"}]}]})
    assert.eq((small.project, small.pool["name"], small.network["name"]), ("default", "default", "lxdbr0"))
    assert.eq(small.nodes[0]["disks"][0]["filesystem"], "ext4")

def test_errors_of_the_file(ctx):
    def node(**f):
        return {"nodes": [dict({"name": "a", "image": "ubuntu:24.04"}, **f)]}

    def disks(*d):
        return node(disks = list(d))

    data = {"name": "data", "size": "1GiB", "mount": "/srv"}
    net = {"name": "n", "subnet": "10.0.0.0/24"}
    for file, want in [
        ([], "want fields"),
        ({"nodes": []}, "want a list of machines"),
        ({"nodes": [{"name": "a"}]}, "a: image None"),
        (dict(node(), nets = 1), "unknown field \"nets\""),
        (dict(node(), pool = {"name": "p", "size": "1GiB"}), "needs driver"),
        (dict(node(), pool = {"name": "p", "driver": "dir", "source": "/etc"}), "unknown field \"source\""),
        (dict(node(), network = {"name": "n", "subnet": "10.0.0.0/31"}), "from /8 to /29"),
        (dict(node(), network = {"name": "n", "subnet": "fd00::/64"}), "IPv4 network"),
        (dict(node(), defaults = {"address": "10.0.0.5"}), "defaults: unknown field \"address\""),
        (node(privileged = True), "node 1: unknown field \"privileged\""),
        (node(name = "a/../b"), "node 1: name"),
        (node(name = "a-"), "node 1: name"),
        (node(image = "images:debian/12"), "/cloud variant"),
        (node(cpus = 0), "a: cpus"),
        (node(cpus = "2"), "a: cpus: want a number"),
        (node(memory = "2"), "a: memory \"2\": want a size"),
        (node(disk = "1GB"), "a: disk"),
        (node(user = "root"), "not root"),
        (node(user = "a b"), "a: user"),
        (node(become = "su"), "sudo or doas"),
        (node(timezone = "../etc"), "a: timezone"),
        (node(packages = ["-y"]), "a: packages"),
        (node(groups = ["a b"]), "a: groups"),
        (node(vars = []), "a: vars: want fields"),
        (dict(node(), pool = []), "pool: want fields"),
        (dict(node(), defaults = None), "defaults: want fields"),
        (node(autostart = "yes"), "a: autostart: want true or false"),
        (node(address = "10.0.0"), "want an IPv4 address"),
        (dict(node(address = "10.1.0.5"), network = net), "10.1.0.5 is not in 10.0.0.0/24"),
        (dict(node(address = "10.0.0.1"), network = net), "the network's own"),
        (dict(node(address = "10.0.0.255"), network = net), "the network's own"),
        (disks(dict(data, name = "a-b")), "a: disks: name"),
        (disks(dict(data, name = "root")), "the machine's own"),
        (disks(dict(data, mount = "/srv/../etc")), "a: disks: mount"),
        (disks(dict(data, mount = "srv")), "a: disks: mount"),
        (disks(dict(data, filesystem = "ntfs")), "ext4 or xfs"),
        (disks({"name": "data", "size": "1GiB", "filesystem": "xfs"}), "filesystem without mount"),
        (disks(data, dict(data, name = "more")), "/srv is there twice"),
        (disks(data, dict(data, mount = "/other")), "data is there twice"),
        (node(networks = [{"name": "lxdbr0", "address": "10.0.0.5"}]), "lxdbr0 is there twice"),
        (node(networks = [{"name": "n"}]), "address None"),
        ({"nodes": node()["nodes"] + [{"name": "A", "image": "x"}]}, "A: two nodes have this name"),
        ({"nodes": [{"name": n, "image": "x", "address": "10.0.0.5"} for n in ["a", "b"]]}, "b: address 10.0.0.5 is also of a"),
    ]:
        o = attempt(check, file)
        assert.true(not o.ok and want in o.error.message, "%r: got %s" % (want, o))

    # a private key given by mistake is not shown
    o = attempt(check, node(keys = ["PRIVATE-TEXT"]))
    assert.contains(o.error.message, "a: keys: want an OpenSSH public key")
    assert.true("PRIVATE-TEXT" not in o.error.message)

def test_first_run(ctx):
    lxd_mock(project = False, ran = {"check": {"rc": 3, "stdout": "", "stderr": "", "truncated": False}})
    spec = read(TEXT)
    out = machines(connect(spec), spec, key = KEY + "\n")
    assert.eq([(m["name"], m["address"], m["host_key"]) for m in out], [("web-01", "10.20.0.11", HOST_KEY), ("db-01", "10.20.0.21", HOST_KEY)])
    assert.eq(mock.calls("lxd.network")[0].args["config"]["ipv4.address"], "10.20.0.1/24")
    assert.eq(mock.calls("lxd.storage_pool")[0].args["config"], {"size": "200GiB"})
    vol = mock.calls("lxd.storage_volume")[0].args
    assert.eq((vol["name"], vol["size"], vol["content_type"]), ("db-01-data", "100GiB", "block"))

    calls = {n: [c.args for c in mock.calls("lxd.instance") if c.args["name"] == n] for n in ["web-01", "db-01"]}
    web = calls["web-01"]
    assert.eq([c["state"] for c in web], ["running"])
    assert.eq(web[0]["profiles"], [])
    assert.eq(web[0]["devices"]["eth0"]["ipv4.address"], "10.20.0.11")
    text = web[0]["config"]["cloud-init.user-data"]
    assert.true(text.startswith("#cloud-config\n"), text)
    cloud = yaml.decode(text)
    assert.eq(cloud["users"][0]["ssh_authorized_keys"], [KEY])
    assert.eq(cloud["packages"], ["sudo", "openssh-server", "e2fsprogs", "xfsprogs", "curl"])
    assert.eq(cloud["runcmd"][0][3:], ["access.sh", "deploy", "sudo"])

    # a second network: the MAC addresses are known once the machine is there, before it starts
    db = calls["db-01"]
    assert.eq([c["state"] for c in db], ["stopped", "running"])
    assert.eq(yaml.decode(db[1]["config"]["cloud-init.network-config"])["config"], [
        {"type": "physical", "name": "eth0", "mac_address": "00:16:3e:00:00:00", "subnets": [{"type": "dhcp"}]},
        {"type": "physical", "name": "eth1", "mac_address": "00:16:3e:00:00:01", "subnets": [{"type": "static", "address": "10.30.0.21/24"}]},
    ])
    assert.eq(db[1]["devices"]["data"], {"type": "disk", "pool": "fast", "source": "db-01-data"})
    assert.eq([c.args["argv"][4:] for c in mock.calls("lxd.exec")], [["apply", "data", "lxd_data", "/var/lib/pgsql", "xfs"]])

def test_hosts(ctx):
    lxd_mock()
    spec = read(TEXT)
    web, db = nodes(connect(spec), spec, key = KEY)
    assert.eq((web.name, web.address, web.user, web.become, db.vars["role"]), ("web-01", "10.20.0.11", "deploy", "sudo", "primary"))

def test_cloud_init_is_merged_last(ctx):
    lxd_mock()
    spec = check({"project": "shop", "nodes": [{"name": "a", "image": "ubuntu:24.04", "address": "10.1.0.5", "become": "doas", "timezone": "Europe/Rome",
                                                "keys": [KEY], "cloud_init": {"packages": ["jq"], "timezone": "UTC", "write_files": [{"path": "/x"}]}}]})
    machines(connect(spec), spec)
    cloud = yaml.decode(mock.calls("lxd.instance")[0].args["config"]["cloud-init.user-data"])
    assert.eq((cloud["packages"][0], cloud["packages"][-1], cloud["timezone"], cloud["write_files"]), ("doas", "jq", "UTC", [{"path": "/x"}]))

def test_leased_address(ctx):
    lxd_mock(state = {"network": {
        "docker0": {"hwaddr": "02:42:00:00:00:00", "addresses": [{"family": "inet", "scope": "global", "address": "172.17.0.1"}]},
        "enp5s0": {"hwaddr": "00:16:3e:00:00:00", "addresses": [{"family": "inet6", "scope": "link", "address": "fe80::1"}, {"family": "inet", "scope": "global", "address": "10.1.0.77"}]},
    }})
    spec = check({"project": "shop", "nodes": [{"name": "a", "image": "ubuntu:24.04", "keys": [KEY]}]})
    assert.eq(machines(connect(spec), spec)[0]["address"], "10.1.0.77")

def test_refused_before_anything_is_made(ctx):
    spec = read(TEXT)
    lx = connect_mocked(spec)
    assert.fails(lambda: machines(lx, spec), "web-01: no public key")
    assert.fails(lambda: machines(lx, spec, key = "PRIVATE"), "want an OpenSSH public key")
    other = check({"nodes": [{"name": "a", "image": "x", "keys": [KEY], "networks": [{"name": "nowhere", "address": "10.9.0.5"}]}]})
    assert.fails(lambda: machines(lx, other), "no network nowhere")
    other = check({"nodes": [{"name": "a", "image": "x", "keys": [KEY], "networks": [{"name": "storage0", "address": "10.9.0.5"}]}]})
    assert.fails(lambda: machines(lx, other), "10.9.0.5 is not in 10.30.0.1/24")
    other = check({"pool": {"name": "nowhere"}, "nodes": [{"name": "a", "image": "x", "keys": [KEY]}]})
    assert.fails(lambda: machines(lx, other), "pool: LXD has no nowhere")
    nothing_made()

def connect_mocked(spec, **kw):
    lxd_mock(**kw)
    return connect(spec)

def nothing_made():
    for op in ["project", "storage_pool", "network", "storage_volume", "instance", "exec"]:
        assert.eq(mock.calls("lxd." + op), [], op)

def test_someone_elses_machine(ctx):
    spec = read(TEXT)
    lx = connect_mocked(spec, instances = [{"name": "web-01", "status": "Running", "config": {}, "devices": {}}])
    assert.fails(lambda: machines(lx, spec, key = KEY), "web-01: LXD has an instance of this name that this module did not make")
    nothing_made()

def rerun(change, restart = False, status = "Running"):
    """Runs the file with one node changed on a machine there; gives the calls of lxd.instance that this run makes."""
    spec = read(TEXT)
    there = made("db-01", spec, status = status)
    before = len(mock.calls("lxd.instance"))
    data = yaml.decode(TEXT)
    data = dict(data, nodes = [dict(data["nodes"][1], **change)])
    changed = check(data)
    lxd_mock(instances = [there])
    machines(connect(changed), changed, key = KEY, restart = restart)
    return [c.args for c in mock.calls("lxd.instance")][before:]

def test_changes(ctx):
    # nothing changed: the same limits and devices, and cloud-init is not touched
    [c] = rerun({})
    assert.eq(c["config"]["limits.memory"], "8GiB")
    assert.eq([k for k in c["config"] if k.startswith("cloud-init") or k == SEED], [])

    # a restart is not made unasked: what needs it is left out
    [c] = rerun({"memory": "16GiB", "autostart": False})
    assert.true("limits.memory" not in c["config"])
    assert.eq(c["config"]["boot.autostart"], "false")

def test_change_with_restart(ctx):
    calls = rerun({"memory": "16GiB", "disk": "30GiB"}, restart = True)
    assert.eq([c["state"] for c in calls], ["stopped", "stopped", "running"])
    assert.eq(calls[0]["config"], {})
    assert.eq((calls[2]["config"]["limits.memory"], calls[2]["devices"]["root"]["size"]), ("16GiB", "30GiB"))

def test_change_of_a_stopped_machine(ctx):
    [c] = rerun({"cpus": 8}, status = "Stopped")
    assert.eq((c["state"], c["config"]["limits.cpu"]), ("running", "8"))

def test_new_disk_needs_no_restart(ctx):
    [c] = rerun({"disks": [{"name": "data", "size": "100GiB", "mount": "/var/lib/pgsql", "filesystem": "xfs"}, {"name": "more", "size": "1GiB"}]})
    assert.eq(c["devices"]["more"]["source"], "db-01-more")

def test_what_needs_a_new_machine(ctx):
    for change, want in [
        ({"image": "ubuntu:24.04"}, "another image:"),
        ({"user": "ops"}, "another user:"),
        ({"packages": []}, "another packages:"),
        ({"cloud_init": {"swap": {}}}, "another cloud_init:"),
        ({"disk": "10GiB"}, "disk, which cannot shrink"),
        ({"disks": []}, "disks, without data"),
        ({"disks": [{"name": "data", "size": "50GiB", "mount": "/var/lib/pgsql", "filesystem": "xfs"}]}, "the size of disk data"),
        ({"networks": []}, "networks, without storage0"),
    ]:
        assert.fails(lambda: rerun(change), want)

def test_left_machine_is_kept(ctx):
    spec = read(TEXT)
    lx = connect_mocked(spec, instances = [{"name": "old", "status": "Running", "config": {OWNER: "yes"}, "devices": {}}])
    machines(lx, spec, key = KEY)
    assert.eq([c for c in mock.calls("lxd.instance") if c.args["name"] == "old" or c.args["state"] == "absent"], [])

def test_failures_name_the_machine(ctx):
    bad = {"rc": 1, "stdout": "", "stderr": "disk data: it holds btrfs, not xfs", "truncated": False}
    spec = read(TEXT)
    lx = connect_mocked(spec, ran = {"check": bad})
    assert.fails(lambda: machines(lx, spec, key = KEY), "db-01: disk data: it holds btrfs")
    lx = connect_mocked(spec, ran = {"cloud-init": bad})
    assert.fails(lambda: machines(lx, spec, key = KEY), "cloud-init did not finish")

def test_fleet(ctx):
    text = fleet([{"name": "a", "address": "10.0.0.5", "user": "ops", "become": "sudo", "groups": ["web"], "vars": {"x": 'a"\n)', "on": True}, "host_key": "ssh-ed25519 K"}])
    assert.true(text.startswith(HEADER))
    for want in ['group("web")\n', 'host("a", address = "10.0.0.5", ', r'vars = {"x": "a\"\n)", "on": True},']:
        assert.contains(text, want)

def params_of(ctx, **p):
    return struct(fleet = ctx.fleet, params = struct(**dict({"nodes": FILE, "key": "", "secrets": "secrets", "fleet": "", "restart": False, "parallel": 2, "url": "", "tls": "secrets/lxd"}, **p)))

def files(texts, public = KEY):
    """The files of the project, and a key pair that is made."""
    def read_file(c):
        text = texts.get(c.args["src"])
        return {"returns": {"content": text}} if text != None else {"error": "no such file"}

    mock.op("local.read", answer = read_file)
    mock.op("local.write")
    mock.op("local.ssh_key", returns = {"path": "secrets/ssh", "public_key": public})

def reader(f):
    """What a course gives setup() to read the files of its project."""
    return local.read(src = f).out.content

def written():
    return {c.args["dest"]: c.args["content"] for c in mock.calls("local.write")}

def test_a_remote_lxd(ctx):
    assert.eq(remote(""), {})
    # a test cannot compare secrets
    far = remote("https://10.0.0.5:8443", "secrets/far")
    assert.eq((far["url"], sorted(far)), ("https://10.0.0.5:8443", ["client_cert", "client_key", "server_cert", "url"]))
    lxd_mock()
    files({FILE: TEXT})
    assert.eq(main(params_of(ctx, url = "https://10.0.0.5:8443")), ["web-01", "db-01"])

def test_course_keeps_other_files(ctx):
    lxd_mock()
    files({FILE: TEXT, "fleet.star": "host(\"mine\")\n"})
    assert.fails(lambda: main(params_of(ctx, fleet = "fleet.star")), "this module did not write it")
    nothing_made()
    assert.eq((written(), mock.calls("local.ssh_key")), ({}, []))

def test_setup_makes_a_key(ctx):
    lxd_mock()
    files({FILE: TEXT})
    assert.eq(main(params_of(ctx, fleet = "fleet.star")), ["web-01", "db-01"])
    assert.eq(mock.calls("local.ssh_key")[0].args["dest"], "secrets/ssh")
    out = written()
    assert.eq(out["secrets/.gitignore"], "*\n")
    assert.true(out["fleet.star"].startswith(HEADER + "# The machines of the LXD project shop.\n"))
    assert.eq(out["fleet.star"].count('ssh_key = secret("file:secrets/ssh")'), 2)
    cloud = yaml.decode(mock.calls("lxd.instance")[0].args["config"]["cloud-init.user-data"])
    assert.eq(cloud["users"][0]["ssh_authorized_keys"], [KEY])

def test_setup_with_other_keys(ctx):
    # with key, and for a node that has keys, sidera finds the private key as ever
    lxd_mock()
    files({FILE: TEXT, "me.pub": KEY})
    main(params_of(ctx, fleet = "fleet.star", key = "me.pub"))
    assert.eq(mock.calls("local.ssh_key"), [])
    assert.true("ssh_key" not in written()["fleet.star"])

    data = yaml.decode(TEXT)
    data = dict(data, nodes = [dict(data["nodes"][0], keys = [KEY]), data["nodes"][1]])
    lxd_mock()
    files({FILE: yaml.encode(data)})
    main(params_of(ctx, fleet = "fleet.star"))
    # written() has the last call: the pair is of one node only
    assert.eq(written()["fleet.star"].count("ssh_key = "), 1)

def test_setup_reads_with_the_reader(ctx):
    # local.read in the module itself would read the files of the module, from Git
    lxd_mock()
    files({})
    texts = {FILE: TEXT, "me.pub": KEY}
    setup(ctx.fleet, lambda f: texts[f], nodes = FILE, key = "me.pub", fleet_file = "")
    assert.eq(mock.calls("local.read"), [])

def test_setup_and_a_fleet_that_is_there(ctx):
    lxd_mock()
    files({FILE: TEXT})
    there = lambda address: struct(all = lambda: [struct(name = "web-01", address = address)])
    assert.fails(lambda: setup(there("10.20.0.99"), reader, nodes = FILE), "web-01: the fleet has it at 10.20.0.99, and it is at 10.20.0.11: run again")
    # the fleet file is right by then
    assert.contains(written()["fleet.star"], "10.20.0.11")

def test_teardown_empties_the_fleet(ctx):
    about = HEADER + "# The machines of the LXD project %s.\n"
    run = lambda: take_down(struct(params = struct(nodes = FILE, project = "shop", fleet = "fleet.star", url = "", tls = "secrets/lxd")))
    for text, want in [(about % "shop" + "host(\"web-01\")\n", {"fleet.star": HEADER}), (about % "other", {}), ("host(\"mine\")\n", {}), (None, {})]:
        lxd_mock(project = False)
        files({FILE: TEXT, "fleet.star": text})
        before = len(mock.calls("local.write"))
        run()
        assert.eq({c.args["dest"]: c.args["content"] for c in mock.calls("local.write")[before:]}, want)

def test_remove(ctx):
    mine = {OWNER: "yes"}
    there = [{"name": "web-01", "config": mine}, {"name": "theirs", "config": {}}]
    volumes = [{"name": n, "config": c, "content_type": "block"} for n, c in [("web-01-data", mine), ("web-01-x-data", mine), ("web-01-more", {}), ("db-01-data", mine)]]
    lxd_mock(instances = there, volumes = volumes)
    lx = connect(struct(project = "shop"))
    assert.fails(lambda: remove(lx, ["web-01", "theirs"]), "theirs: this module did not make it")
    nothing_made()
    remove(lx, ["web-01"])
    assert.eq([(c.args["name"], c.args["state"]) for c in mock.calls("lxd.instance")], [("web-01", "absent")])
    assert.eq(mock.calls("lxd.storage_volume"), [])
    remove(lx, ["web-01"], volumes = True)
    assert.eq([(c.args["name"], c.args["state"]) for c in mock.calls("lxd.storage_volume")], [("web-01-data", "absent")])

def test_remove_keeps_what_was_written(ctx):
    data = {"root": {"type": "disk", "path": "/", "pool": "fast"}, "data": {"type": "disk", "pool": "fast", "source": "db-01-data"}}
    one = {"config": {OWNER: "yes"}, "status": "Running", "devices": data}
    lxd_mock(instances = [
        dict(one, name = "db-01"),
        dict(one, name = "db-02", status = "Stopped"),
        dict(one, name = "web-01", devices = {"root": data["root"]}),
    ])
    lx = connect(struct(project = "shop"))

    # only a machine that runs and has disks that stay is shut down first
    remove(lx, ["db-01"])
    remove(lx, ["db-02"])
    remove(lx, ["web-01"])
    remove(lx, ["db-01"], volumes = True)
    want = [("db-01", "stopped"), ("db-01", "absent"), ("db-02", "absent"), ("web-01", "absent"), ("db-01", "absent")]
    assert.eq([(c.args["name"], c.args["state"]) for c in mock.calls("lxd.instance")], want)

def test_states_and_power(ctx):
    mine = {OWNER: "yes"}
    lxd_mock(instances = [{"name": "web-01", "status": "Running", "config": mine}, {"name": "theirs", "status": "Running", "config": {}}])
    lx = connect(struct(project = "shop"))
    assert.eq(states(lx), {"web-01": "Running"})
    for name in ["theirs", "web-1"]:
        assert.fails(lambda: power(lx, name, "stopped"), "%s: no machine of this module in the project shop: it has web-01" % name)
    assert.fails(lambda: power(lx, "web-01", "absent"), "want running, stopped or off")
    nothing_made()
    assert.true(power(lx, "web-01", "stopped"))
    assert.true(power(lx, "web-01", "running"))
    assert.true(power(lx, "web-01", "off"))
    assert.eq([(c.args["name"], c.args["state"], c.args["wait_agent"]) for c in mock.calls("lxd.instance")], [("web-01", "stopped", False), ("web-01", "running", True), ("web-01", "off", False)])

def absent(op):
    return [c.args["name"] for c in mock.calls(op) if c.args["state"] == "absent"]

def test_teardown(ctx):
    mine = {OWNER: "yes"}
    spec = read(TEXT)
    left = {"name": "left-the-file", "status": "Stopped", "config": mine}
    there = [{"name": "web-01", "status": "Running", "config": mine}, left]

    # nothing goes when something is not the module's
    lxd_mock(instances = there + [{"name": "theirs", "status": "Running", "config": {}}])
    assert.fails(lambda: teardown(connect(spec), spec), "this module did not make theirs")
    lxd_mock(instances = there, mark = "")
    assert.fails(lambda: teardown(connect(spec), spec), "this module did not make the network shopbr0, the project shop")
    nothing_made()

    lxd_mock(instances = there, volumes = [{"name": n, "config": c, "content_type": "block"} for n, c in [("web-01-data", mine), ("gone-data", mine), ("other", {})]])
    teardown(connect(spec), spec)
    assert.eq(sorted(absent("lxd.instance")), ["left-the-file", "web-01"])
    # each once or twice: the mocked LXD still lists what was deleted
    assert.eq(sorted({n: True for n in absent("lxd.storage_volume")}), ["gone-data", "web-01-data"])
    assert.eq((absent("lxd.project"), absent("lxd.network")), (["shop"], ["shopbr0"]))
    assert.eq(mock.calls("lxd.storage_pool"), [])

def test_teardown_again(ctx):
    spec = read(TEXT)
    lxd_mock(project = False)
    teardown(connect(spec), spec)
    assert.eq(mock.calls("lxd.instance"), [])
    spec = check(dict(yaml.decode(TEXT), project = "default"))
    assert.fails(lambda: teardown(connect(spec), spec), "the project default stays")
