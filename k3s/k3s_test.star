"""Tests of k3s/k3s.star and k3s/ops.star against a mocked cluster.

sidera course test k3s
"""

load("//k3s/k3s.star", "AT_ONCE", "HASHES", "PARTS", "VERSION", "cluster", "full", "order", "settings")
load("//k3s/ops.star", "hashed", "kubeconfig", "rejoin", "remove", "status", "stop", "uninstall", "upgrade")

CA = "c" * 64
V36 = "1.36.8+k3s1"

def world(servers = 3, agents = 2, joined = (), runs = VERSION, down = (), changed = (), families = {}, look = {}, etcd = True, closed = (), overlay = True, stuck = "", other_token = "", memory = 4096, version = {}, late = False):
    """Hosts s1, s2... and a1, a2..., of which some are in the cluster already.

    A new one gets in as its service starts, and an old one runs what was downloaded once
    it restarts. changed names the parts of paths whose file.content has a new text; look
    adds lines to what a host says of itself; closed are ports that nobody gets through to; with
    late the cluster has not noticed who is down.
    """
    srv = [host("s%d" % i, address = "10.0.0.%d" % i) for i in range(1, servers + 1)]
    agt = [host("a%d" % i, address = "10.0.1.%d" % i) for i in range(1, agents + 1)]
    joined = [h.name for h in srv + agt] if joined == "all" else list(joined)
    first = ([n for n in joined if n.startswith("s")] or [""])[0]

    def running(name):
        starts = [c.args["state"] for c in mock.calls("service.service") if c.host == name and c.args["name"].startswith("k3s") and c.args.get("state") in ["started", "stopped"]]
        if starts and starts[-1] == "stopped" and [c for c in mock.calls("service.restart") if c.host == name]:
            return True
        return starts[-1] == "started" if starts else name in joined and name not in down

    def runs_now(name):
        new = [c.args["url"] for c in mock.calls("file.download") if c.host == name]
        moved = [c for c in mock.calls("service.restart") if c.host == name] or name not in joined
        return VERSION if new and moved and name != stuck else version.get(name, runs)

    def query(c):
        src, out = c.args.get("src") or "", ""
        if src.endswith("/look.sh"):
            lines = ["clock 1000", "interface eth0"]
            if c.host in joined:
                lines += ["cluster k3s", "version " + version.get(c.host, runs), "joined yes", "port 10250", "port 6443"]
                if c.host.startswith("s"):
                    lines += ["server yes", "cluster-cidr_was 10.42.0.0/16", "service-cidr_was 10.43.0.0/16"] + (["etcd yes"] if etcd else [])
                    lines += ["founder yes"] if c.host == first else ["server_was https://10.0.0.1:6443"]
            out = "\n".join(look.get(c.host, []) + lines)
        elif src.endswith("/nodes.sh"):
            if not running(c.host):
                return {"fails": "exit_code", "message": "refused"}
            gone = [x.args["args"][2] for x in mock.calls("cmd.sh") if (x.args.get("args") or [""])[0] == "delete"]
            for h in srv + agt:
                started = [x for x in mock.calls("service.service") if x.host == h.name and x.args.get("state") == "started"]
                if (h.name in joined or started) and h.name not in gone:
                    s = h.name.startswith("s")
                    out += "%s %s %s %s - v%s 10.42.%s.0/24\n" % (h.name, "true" if s else "-", ("True" if etcd else "-") if s else "-", "True" if (late or running(h.name)) and h.name != stuck else "Unknown", runs_now(h.name), h.address[-1])
        elif src.endswith("/ways.sh"):
            out = "\n".join([p for p in c.args["args"] if p not in closed])
        elif src.endswith("/overlay.sh") and not overlay:
            return {"fails": "exit_code", "message": "no answer from 10.42.1.0"}
        elif src.endswith("/last.sh"):
            out = "etcd-snapshot-s1-1798755229"
        elif src.endswith("/certificates.sh"):
            out = json.encode({"Certificates": [{"Usages": ["CertSign"], "ExpiryTime": "2020"}, {"Usages": ["ClientAuth"], "ExpiryTime": "2028"}, {"Usages": ["ServerAuth"], "ExpiryTime": "2027"}]})
        return {"returns": {"stdout": out, "exit_code": 0}}

    def gather(c):
        if "os" in c.args["subsets"]:
            return {"returns": {"os": {"family": families.get(c.host, "debian"), "id": "x", "version": "1", "name": "x 1", "kernel": "Linux", "release": "6", "arch": "x86_64", "hostname": "h"}}}
        address = [h.address for h in srv + agt if h.name == c.host][0]
        return {"returns": {"hardware": {"cpus": 2, "memory_mb": memory}, "net": {"fqdn": "h", "addresses": [{"interface": "eth0", "address": address, "prefix": 24, "family": "ipv4"}]}}}

    mock.op("facts.gather", answer = gather)
    mock.op("cmd.query", answer = query)
    mock.op("cmd.sh", answer = lambda c: {"returns": {"stdout": "\n".join([p for p in c.args.get("args") or [] if p not in closed]), "exit_code": 0}})
    mock.op("file.content", answer = lambda c: {"changed": c.host not in joined or [x for x in changed if x in c.host + c.args["path"]] != []})
    mock.op("file.stat", answer = lambda c: {"returns": {"exists": "server-ca" not in c.args["path"] or c.host.startswith("s"), "sha256": CA}})
    mock.op("service.service", answer = lambda c: {"changed": c.args.get("state") == "started" and c.host not in joined})
    mock.op("cmd.ensure", answer = lambda c: {"fails": "precondition", "message": "another token"} if c.host == other_token and c.args["src"].endswith("token.sh") else {})
    for op in ["file.directory", "file.download", "file.copy", "file.absent", "file.fetch", "pkg.package", "service.restart", "local.password"]:
        mock.op(op)
    return srv, agt

def files(host):
    return {c.args["path"]: c.args for c in mock.calls("file.content") if c.host == host}

def config(host):
    return json.decode(files(host)["/etc/rancher/k3s/config.yaml"]["data"].partition("\n")[2])

def started():
    return [c.host for c in mock.calls("service.service") if c.args.get("state") == "started" and c.args["name"].startswith("k3s")]

def restarted():
    return [c.host for c in mock.calls("service.restart")]

def nothing_changed():
    for op in ["file.content", "file.download", "file.directory", "service.service", "service.restart", "cmd.sh", "cmd.ensure", "local.password", "pkg.package", "file.absent"]:
        assert.eq([c for c in mock.calls(op) if not (c.args.get("src") or "").endswith("/ways.bash.sh")], [])

def test_new_cluster(ctx):
    srv, agt = world(families = {"s2": "redhat", "a2": "alpine"})
    assert.eq(cluster(srv, agt, settings(address = "k8s.example.com", disable = ["traefik"], config = {"kubelet-arg": ["max-pods=200"]})), "https://k8s.example.com:6443")
    # the first server alone, then the others in turn, then the agents
    order_ = started()
    assert.eq(order_[:3], ["s1", "s2", "s3"])
    assert.eq(sorted(order_[3:]), ["a1", "a2"])
    assert.eq(restarted(), [])
    c = config("s1")
    assert.eq([c.get("cluster-init"), c.get("server"), c["secrets-encryption"], c["flannel-backend"]], [True, None, True, "vxlan"])
    assert.eq([c["node-name"], c["node-ip"], c["tls-san"], c["disable"], c["kubelet-arg"]], ["s1", "10.0.0.1", ["k8s.example.com", "10.0.0.1"], ["traefik"], ["max-pods=200"]])
    # what all servers must have in common comes from one place
    for key in ["cluster-cidr", "service-cidr", "disable", "secrets-encryption", "flannel-backend", "etcd-snapshot-retention"]:
        assert.eq(config("s2")[key], c[key])
    assert.eq([config(n)["server"] for n in ["s2", "s3", "a1"]], ["https://10.0.0.1:6443"] * 3)
    assert.eq("agent-token-file" in config("a1") or "tls-san" in config("a1"), False)
    # the services
    assert.contains(files("s1")["/etc/systemd/system/k3s.service"]["data"], "ExecStart=/usr/local/bin/k3s server\n")
    assert.contains(files("a1")["/etc/systemd/system/k3s-agent.service"]["data"], "KillMode=process\nDelegate=yes\n")
    assert.eq([(c.host, c.args["name"]) for c in mock.calls("pkg.package")], [("a2", "iptables")])
    assert.contains(files("a2")["/etc/init.d/k3s-agent"]["data"], "command_args=\"agent\"")
    # the program, with its hash
    assert.eq({c.args["sha256"]: True for c in mock.calls("file.download")}.keys(), [HASHES[VERSION]["amd64"]])

def test_starts_the_servers_together_when_none_runs(ctx):
    # after uninstall() without data: etcd still counts three, so one alone waits for ever
    srv, agt = world(joined = "all", down = ["s1", "s2", "s3", "a1", "a2"], changed = ["/usr/", "/etc/systemd"])
    cluster(srv, agt, settings())
    calls = [(c.host, c.args["name"]) for c in mock.calls("service.service") if c.args.get("state") == "started"]
    assert.eq(sorted([h for h, _ in calls[:3]]), ["s1", "s2", "s3"])
    # each settings file is there before the first start, and is the one that it had
    assert.eq([config("s1").get("cluster-init"), config("s2")["server"], config("s3")["server"]], [True, "https://10.0.0.1:6443", "https://10.0.0.1:6443"])

def test_one_silent_server_is_no_reason_to_start_all(ctx):
    srv, agt = world(joined = "all", down = ["s2"], changed = ["s1/etc/rancher/k3s/config.yaml"])
    r = attempt(lambda: cluster(srv, agt, settings()))
    # s1 would leave one of three
    assert.eq(r.ok, False)
    assert.contains(r.error.message, "s2")
    assert.eq(restarted(), [])

def test_an_agent_of_a_single_server_can_go(ctx):
    # SQLite: no etcd, so no majority to lose
    srv, agt = world(servers = 1, joined = "all", etcd = False)
    remove(srv, agt, "a1")
    assert.contains([c.args["path"] for c in mock.calls("file.absent") if c.host == "a1"], "/var/lib/rancher/k3s")

def test_remove_spares_a_node_of_another_cluster(ctx):
    srv, agt = world(joined = "all")
    mock.op("file.stat", answer = lambda c: {"returns": {"exists": True, "sha256": "d" * 64 if c.host == "a1" else CA}})
    r = attempt(remove, srv, agt, "a1")
    assert.contains(r.error.message, "a1 is a node of another cluster than s1")
    nothing_changed()

def test_tokens(ctx):
    srv, agt = world()
    cluster(srv, agt, settings())
    assert.eq([c.args["dest"] for c in mock.calls("local.password")], ["secrets/k3s-k3s/server-token", "secrets/k3s-k3s/agent-token"])
    # each in a file of root's that no diff shows
    for h in srv + agt:
        t = files(h.name)["/etc/rancher/k3s/token"]
        assert.eq([t["mode"], t.get("data"), type(t["secret_data"])], ["0600", None, "secret"])
    # an agent never gets the token of the servers
    assert.true("/etc/rancher/k3s/agent-token" not in files("a1"))
    assert.true("/etc/rancher/k3s/agent-token" in files("s2"))
    # in no argument, and in no file that is shown
    for op in ["cmd.query", "cmd.sh", "cmd.ensure"]:
        for c in mock.calls(op):
            assert.true("token" not in str(c.args), str(c.args))

def test_one_server(ctx):
    srv, agt = world(servers = 1, agents = 0, etcd = False)
    assert.eq(cluster(srv, agt, settings()), "https://10.0.0.1:6443")
    # SQLite: no etcd, and nothing to try between nodes
    assert.eq([k for k in config("s1") if k.startswith("etcd") or k == "cluster-init"], [])
    assert.eq([c for c in mock.calls("cmd.sh")], [])

def test_second_run(ctx):
    srv, agt = world(joined = "all")
    cluster(srv, agt, settings())
    assert.eq(restarted(), [])
    # the program is the one that the cluster has, and the ports are in use
    assert.eq(mock.calls("cmd.sh"), [])

def test_new_agent(ctx):
    srv, agt = world(joined = ["s1", "s2", "s3", "a1"])
    cluster(srv, agt, settings())
    assert.eq(restarted(), [])
    # only what goes to or from the new one is tried
    tried = {c.host: c.args["args"] for c in mock.calls("cmd.sh")}
    assert.eq(tried["a1"], ["10.0.1.2:10250"])
    assert.eq(tried["a2"], ["10.0.0.1:10250", "10.0.0.1:6443", "10.0.0.2:10250", "10.0.0.2:6443", "10.0.0.3:10250", "10.0.0.3:6443", "10.0.1.1:10250"])

def test_changed_setting(ctx):
    srv, agt = world(joined = "all", changed = ["config.yaml"])
    cluster(srv, agt, settings())
    assert.eq(restarted(), ["s1", "s2", "s3", "a1", "a2"])

def test_no_restart_without_the_others(ctx):
    srv, agt = world(joined = "all", changed = ["config.yaml"], down = ["s3"])
    # s3 is not ready: s1 must not stop as well
    assert.fails(lambda: cluster(srv, agt, settings()), "not ready: s3")
    assert.eq(restarted(), [])

def test_many_agents(ctx):
    srv, agt = world(servers = 1, agents = AT_ONCE + 2, etcd = False)
    cluster(srv, agt, settings())
    assert.eq(len(started()), AT_ONCE + 3)
    # those of the second group are the last
    assert.eq(sorted(started()[-2:]), ["a21", "a22"])

def test_another_first_server(ctx):
    # the one that all had joined is gone; s2 takes its place, and s3 stays with s2
    srv, agt = world(joined = ["s2", "s3"], look = {"s2": [], "s3": ["server_was https://10.0.0.2:6443"]})
    cluster(srv, [], settings())
    assert.eq([config("s2").get("cluster-init"), config("s2").get("server")], [True, None])
    assert.eq(config("s3")["server"], "https://10.0.0.2:6443")
    assert.eq(config("s1")["server"], "https://10.0.0.2:6443")

def test_from_one_server_to_three(ctx):
    srv, agt = world(joined = ["s1"], agents = 0, etcd = False, changed = ["s1/etc/rancher/k3s/config.yaml"])
    assert.fails(lambda: cluster(srv, agt, settings()), "keeps the cluster in SQLite")
    nothing_changed()
    cluster(srv, agt, settings(backup_taken = True))
    assert.eq(config("s1")["cluster-init"], True)
    assert.eq(restarted(), ["s1"])

def test_selinux(ctx):
    srv, agt = world(families = {"s1": "redhat"}, servers = 1, agents = 0, etcd = False, look = {"s1": ["selinux yes", "missing br_netfilter", "kernel 6.12.0-1.el10", "extra yes"]})
    cluster(srv, agt, settings())
    assert.eq(config("s1")["selinux"], True)
    assert.eq([c.args["name"] for c in mock.calls("pkg.package")], ["container-selinux", "k3s-selinux", "kernel-modules-extra-6.12.0-1.el10"])
    assert.contains(files("s1")["/etc/yum.repos.d/rancher-k3s.repo"]["data"], "gpgcheck=1")

def test_airgap(ctx):
    srv, agt = world(servers = 1, agents = 0, etcd = False)
    cluster(srv, agt, settings(airgap = True))
    assert.eq([c.args["dest"] for c in mock.calls("file.download")], ["/usr/local/bin/k3s", "/var/lib/rancher/k3s/agent/images/k3s-airgap-images-amd64.tar.zst"])

def test_taint_and_encrypt(ctx):
    srv, agt = world()
    cluster(srv, agt, settings(taint = True, encrypt = True))
    assert.eq(config("s1")["flannel-backend"], "wireguard-native")
    assert.eq([c.args["args"] for c in mock.calls("cmd.ensure") if c.args["src"].endswith("taint.sh")], [["s1", "yes"], ["s2", "yes"], ["s3", "yes"]])
    assert.fails(lambda: cluster(srv, [], settings(taint = True)), "no agent to run them")

def test_refused_before_any_change(ctx):
    def refused(message, s = settings(), drop = 0, **kw):
        srv, agt = world(**kw)
        assert.fails(lambda: cluster(srv[drop:], agt, s), message)
        nothing_changed()

    refused("2 servers: want 1, 3 or 5", servers = 2)
    refused("a2 runs x 1", families = {"a2": "freebsd"})
    refused("a k3s that this module did not make: /usr/bin/k3s", look = {"s2": ["foreign /usr/bin/k3s"]})
    refused("s1 is in the cluster other", look = {"s1": ["cluster other"]})
    refused("s1 has 1500 MB of memory: want 2 GB", memory = 1500)
    refused("the clocks differ by 200 seconds", look = {"a1": ["clock 1200"]})
    refused("something listens on 6443, which k3s needs", look = {"s3": ["port 6443"]})
    refused("runs the kernel 6.1 without the modules vxlan: restart it", look = {"a1": ["missing vxlan", "kernel 6.1"]})
    refused("the network of the pods is 10.42.0.0/16, and cannot become 10.50.0.0/16", s = settings(pods = "10.50.0.0/16"), joined = "all")
    refused("the cluster has 1.36.8+k3s1: upgrade.star moves it", s = settings(version = "1.37.4"), joined = "all", runs = V36)
    refused("an upgrade broke off", joined = "all", version = {"s1": V36})
    refused("does not know the hash of k3s 1.37.9+k3s1: give it as amd64", s = settings(version = "1.37.9"))
    refused("from a1 to s1, port 6443/tcp", closed = ["10.0.0.1:6443"])
    refused("a1 is a server in the cluster", look = {"a1": ["server yes", "joined yes"]})

def test_tokens_cannot_change(ctx):
    srv, agt = world(joined = "all", other_token = "s2")
    assert.fails(lambda: cluster(srv, agt, settings()), "s2 (/etc/rancher/k3s/token)")
    assert.eq(mock.calls("file.content") + mock.calls("service.service") + mock.calls("file.download"), [])
    # every node is asked, a server for both, and the token is no argument
    asked = [c for c in mock.calls("cmd.ensure")]
    assert.eq(len(asked), 8)
    assert.eq(sorted({type(c.args["secret_env"]["TOKEN"]): True for c in asked}), ["secret"])

def test_small(ctx):
    srv, agt = world(memory = 1500)
    cluster(srv, agt, settings(small = True))
    assert.eq(len(started()), 5)

def test_waits_for_each_node(ctx):
    for name in ["s1", "s2", "a1"]:
        srv, agt = world(stuck = name)
        assert.fails(lambda: cluster(srv, agt, settings()), name + " is not ready")

def test_pods_do_not_meet(ctx):
    srv, agt = world(overlay = False)
    assert.fails(lambda: cluster(srv, agt, settings()), "Port 8472/udp")
    # nor does the next run take it for whole
    srv, agt = world(overlay = False, joined = "all")
    assert.fails(lambda: cluster(srv, agt, settings()), "Port 8472/udp")

def test_settings(ctx):
    assert.fails(lambda: settings(name = "a b"), "want letters")
    assert.fails(lambda: settings(disable = ["nginx"]), "want some of " + ", ".join(PARTS))
    assert.fails(lambda: settings(config = {"token": "x"}), "the module writes this itself")
    assert.fails(lambda: settings(pods = "10.42.0.0"), "want one such as")
    assert.fails(lambda: settings(address = "https://x"), "without a port")
    assert.fails(lambda: settings(keep = 0), "one snapshot at least")
    assert.fails(lambda: settings(token = secret("env:T")), "both tokens")
    assert.fails(lambda: settings(version = "latest"), "want one such as")
    assert.eq([full("v1.37.4"), full("1.37.4+k3s2")], ["1.37.4+k3s1", "1.37.4+k3s2"])
    assert.true(order("1.37.4+k3s2") > order("1.37.4") and order("1.37.10") > order("1.37.9+k3s3"))
    assert.eq(hashed(["amd64=" + CA]), {"amd64": CA})
    assert.fails(lambda: hashed(["x86=" + CA]), "want amd64=SHA256")
    # the module's own table
    assert.eq(sorted(HASHES, key = order)[-1], VERSION)
    for v, h in HASHES.items():
        assert.eq(sorted(h), ["amd64", "amd64-images", "arm64", "arm64-images"])

def test_status(ctx):
    srv, agt = world(joined = "all", down = ["s1"])
    st = status(srv, agt[:1])
    assert.eq(st["nodes"]["s1"], "not ready, 1.37.4+k3s1, server")
    assert.eq([st["strangers"], st["missing"], st["etcd"]], [["a2"], [], "2 of 3 members"])
    assert.eq(st["certificates"], {"s2": "2027", "s3": "2027"})
    srv, agt = world(joined = "all", servers = 1, agents = 0, down = ["s1"])
    assert.fails(lambda: status(srv, agt), "no server answers")

def commands():
    return [c.args["args"][0] for c in mock.calls("cmd.sh") if c.args.get("args")]

def test_stop_and_rejoin(ctx):
    srv, agt = world(joined = "all")
    assert.eq(stop(srv, agt, "s1")["nodes"]["s1"], "not ready, 1.37.4+k3s1, server")
    assert.eq(commands(), ["drain"])
    # drained by another one, as it is about to stop
    assert.eq(mock.calls("cmd.sh")[0].host, "s2")
    assert.eq([c.args["src"] for c in mock.calls("cmd.ensure")], ["k3s/scripts/killall.sh"])
    assert.fails(lambda: stop(srv, agt, "s2"), "not ready: s1")
    rejoin(srv, agt, "s1")
    assert.eq(commands(), ["drain", "uncordon"])

def test_ready_is_not_believed(ctx):
    # s1 has just stopped, and the cluster says that it is ready still
    srv, agt = world(joined = "all", down = ["s1"], late = True)
    assert.eq(status(srv, agt)["nodes"]["s1"], "ready, 1.37.4+k3s1, server")
    assert.fails(lambda: stop(srv, agt, "s2"), "not ready: s1")
    nothing_changed()

def test_stop_refusals(ctx):
    srv, agt = world(joined = "all", servers = 1, agents = 1, etcd = False)
    assert.fails(lambda: stop(srv, agt, "s1"), "the only server")
    assert.fails(lambda: stop(srv, agt, "x"), "not among the hosts")
    nothing_changed()

def test_upgrade(ctx):
    srv, agt = world(joined = "all", runs = V36)
    got = upgrade(srv, agt, "1.37.4")
    assert.eq(got, {n: VERSION for n in ["s1", "s2", "s3", "a1", "a2"]})
    assert.eq(restarted(), ["s1", "s2", "s3", "a1", "a2"])
    # the snapshot is there before the first node changes
    assert.eq(mock.calls("cmd.sh")[0].args["args"], ["before-1.37.4-k3s1"])

def test_upgrade_with_drain(ctx):
    srv, agt = world(joined = "all", runs = V36, servers = 3, agents = 0)
    upgrade(srv, agt, "1.37.4", drain = True)
    assert.eq(commands()[1:], ["drain", "uncordon"] * 3)
    assert.eq([c.host for c in mock.calls("cmd.sh")][1:3], ["s2", "s2"])

def test_upgrade_of_sqlite(ctx):
    srv, agt = world(joined = "all", runs = V36, servers = 1, agents = 1, etcd = False)
    upgrade(srv, agt, "1.37.4")
    # copied while k3s is stopped
    assert.eq([(c.args["src"], c.args["args"]) for c in mock.calls("cmd.ensure")], [("k3s/scripts/copy.sh", [VERSION])])
    assert.eq([c.args["state"] for c in mock.calls("service.service")], ["stopped"])

def test_upgrade_goes_on(ctx):
    srv, agt = world(joined = "all", runs = V36, version = {"s1": VERSION, "s2": VERSION})
    upgrade(srv, agt, "1.37.4")
    assert.eq(restarted(), ["s3", "a1", "a2"])
    # the snapshot is of the first run
    assert.eq(mock.calls("cmd.sh"), [])

def test_upgrade_stops_at_the_first_failure(ctx):
    srv, agt = world(joined = "all", runs = V36, stuck = "s2")
    # it is not ready from the start here
    assert.fails(lambda: upgrade(srv, agt, "1.37.4"), "not ready: s2")
    nothing_changed()

def test_upgrade_refusals(ctx):
    srv, agt = world(joined = "all")
    assert.fails(lambda: upgrade(srv, agt, "1.36.8"), "a downgrade is refused")
    assert.fails(lambda: upgrade(srv, agt, "1.39.0"), "one minor version at a time")
    assert.fails(lambda: upgrade(srv, agt, "1.38.0"), "does not know the hash")
    assert.fails(lambda: upgrade(srv, agt, "1.37.4", at_once = 0), "want 1 to")
    assert.eq(upgrade(srv, agt, "1.37.4")["s1"], VERSION)
    nothing_changed()

def test_remove(ctx):
    srv, agt = world(joined = "all")
    remove(srv, agt, "s3")
    # forgotten while it runs, as etcd needs its majority for that, and once more after
    assert.eq(commands(), ["drain", "delete", "delete"])
    paths = [c.args["path"] for c in mock.calls("file.absent") if c.host == "s3"]
    # its token goes first, so that it does not join again
    assert.eq(paths[0], "/etc/rancher/k3s/token")
    assert.true("/var/lib/rancher/k3s" in paths)
    assert.eq([c for c in mock.calls("file.absent") if c.host != "s3"], [])

def test_a_host_that_is_no_node(ctx):
    # s3 was removed, and the fleet names it still
    srv, agt = world(joined = ["s1", "s2", "a1", "a2"])
    remove(srv, agt, "a1")
    assert.eq(commands(), ["drain", "delete", "delete"])

def test_remove_a_dead_host(ctx):
    srv, agt = world(joined = "all", down = ["s3"])
    remove(srv, agt, "s3", gone = True)
    assert.eq(commands(), ["delete"])
    for op in ["facts.gather", "cmd.ensure", "service.service", "file.absent"]:
        assert.eq([c for c in mock.calls(op) if c.host == "s3"], [])

def test_uninstall(ctx):
    srv, agt = world(joined = "all")
    uninstall(srv, agt)
    paths = [c.args["path"] for c in mock.calls("file.absent") if c.host == "s1"]
    assert.eq(paths, ["/etc/systemd/system/k3s.service", "/etc/systemd/system/k3s-agent.service", "/usr/local/bin/k3s"])
    assert.fails(lambda: uninstall(srv, agt, data = True, confirm = "x"), "give confirm = \"k3s\"")
    uninstall(srv, agt, data = True, confirm = "k3s")
    assert.true("/var/lib/rancher/k3s" in [c.args["path"] for c in mock.calls("file.absent") if c.host == "a1"])

def test_uninstall_leaves_others_alone(ctx):
    srv, agt = world(look = {"a1": ["foreign /usr/bin/k3s"], "a2": ["cluster shop"]})
    assert.fails(lambda: uninstall(srv, agt), "not of the cluster k3s: a1, a2")
    nothing_changed()

def test_kubeconfig(ctx):
    srv, agt = world(joined = "all", down = ["s1"])
    kubeconfig(srv, "secrets/k3s.yaml")
    assert.eq([(c.host, c.args["args"][0]) for c in mock.calls("cmd.sh")], [("s2", "10.0.0.2")])
    assert.eq([c.args["dest"] for c in mock.calls("file.fetch")], ["secrets/k3s.yaml"])
    # no second copy stays on the server
    assert.eq([c.args["path"] for c in mock.calls("file.absent")], ["/etc/rancher/k3s/k3s-elsewhere.yaml"])
