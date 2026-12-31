"""Tests of the module spire against mocked operations.

sidera course test spire
"""

load("//spire/discovery.star", "discovery")
load("//spire/ops.star", "status", "uninstall", "upgrade")
load("//spire/spire.star", "EXTRAS", "PROVIDER", "RELEASES", "address_of", "allowed", "attestor", "domain", "entries_of", "settings")
load("//spire/x509pop.star", "x509pop")

def machines():
    """The host of the server, and those of the agents."""
    return host("s1", address = "10.0.0.1"), [host("a1", address = "10.0.0.2"), host("a2", address = "10.0.0.3")]

NODE = attestor(
    "lxd_iid", server = {"proof_mode": "file_pull"}, agents = {"a1": {"claim": {"project": "p"}}, "a2": {"claim": {"project": "p"}}},
    ids = {"a1": "/spire/agent/lxd_iid/lxd/u1", "a2": "/spire/agent/lxd_iid/lxd/u2"}, selectors = ["lxd_iid:project:p"],
    server_cmd = "/usr/bin/lxd-server-plugin", agent_cmd = "/usr/bin/lxd-agent-plugin", after = ["lxd-agent"],
)
WEB = {"path": "/web", "selectors": ["unix:user:www-data"], "dns": ["web.example.org"], "ttl": 600}

def entry(id, path, parent, selectors, dns = [], ttl = 0):
    """An entry as spire-server entry show -output json gives it."""
    return {
        "id": id, "spiffe_id": {"trust_domain": "example.org", "path": path}, "parent_id": {"trust_domain": "example.org", "path": parent},
        "selectors": [{"type": s.partition(":")[0], "value": s.partition(":")[2]} for s in selectors], "dns_names": dns, "x509_svid_ttl": ttl,
    }

ENTRIES = [entry("sidera.nodes", "/nodes", "/spire/server", ["lxd_iid:project:p"]), entry("sidera.web", "/web", "/nodes", WEB["selectors"], WEB["dns"], 600)]

def hosts_of(versions, entries = [], known = NODE.ids.values(), changed = False, runs = {}, ready = True, bundle = False, family = "debian", conf = {}, provider = {}, serving = True):
    """The hosts: versions has what each has in use, by HOST; entries are those of the server."""
    def query(c):
        src, args = c.args.get("src") or "", c.args.get("args") or []
        out, code = "", 0
        if src.endswith("/installed.sh") and args == [PROVIDER]:
            out = provider.get(c.host, "")
        elif src.endswith("/keys.sh"):
            if not serving:
                return {"fails": "exit_code", "message": "no keys"}
        elif src.endswith("/public.sh"):
            out = "PUBLIC"
        elif src.endswith("/installed.sh"):
            out = "1.16.1" if [x for x in mock.calls("file.link") if x.host == c.host] and changed else versions.get(c.host, "")
        elif src.endswith("/releases.sh"):
            out = "/opt/spire-1.15.5\n/opt/spire-1.16.1\n"
        elif src.endswith("/api.sh"):
            what = args[2:4]
            if what == ["bundle", "show"]:
                out = "BUNDLE"
            elif what == ["entry", "show"]:
                out = json.encode({"entries": entries, "next_page_token": ""})
            elif what == ["agent", "list"]:
                out = json.encode({"agents": [{"id": {"trust_domain": "example.org", "path": p}, "x509svid_expires_at": "99", "selectors": [{"type": "t", "value": "v"}], "banned": False} for p in known]})
            elif not ready:
                return {"fails": "exit_code", "message": "not ready"}
        elif "/proc/" in (c.args.get("script") or ""):
            restarted = [x for x in mock.calls("service.restart") if x.host == c.host]
            out = "/opt/spire-%s/bin/x" % ("1.16.1" if restarted else runs.get(c.host, versions.get(c.host, "")))
        elif "fingerprint" in (c.args.get("script") or ""):
            out = "sha1 Fingerprint=AB:CD\n"
        elif "cat" in (c.args.get("script") or ""):
            out = json.encode(conf) if conf else ""
        return {"returns": {"stdout": out, "exit_code": code}}

    mock.op("facts.gather", returns = {"os": {"family": family, "id": "ubuntu", "version": "26.04", "name": "Ubuntu", "kernel": "Linux", "release": "7", "arch": "x86_64", "hostname": "h"}})
    mock.op("cmd.query", answer = query)
    mock.op("file.stat", answer = lambda c: {"returns": {"exists": bundle or not c.args["path"].endswith("bundle.pem"), "sha256": "c0ffee"}})
    for op in ["file.content", "file.link"]:
        mock.op(op, changed = changed)
    for op in ["cmd.sh", "cmd.ensure", "file.absent", "file.directory", "file.download", "file.unpack", "pkg.package", "service.restart", "service.service", "user.group", "user.user"]:
        mock.op(op)

def files():
    return {(c.host, c.args["path"]): c.args["data"] for c in mock.calls("file.content")}

def nothing_changed():
    for op in ["file.content", "file.link", "file.absent", "file.directory", "service.restart", "cmd.sh"]:
        assert.eq(mock.calls(op), [], op)

NOW = {"s1": "1.16.1", "a1": "1.16.1", "a2": "1.16.1"}

def test_a_new_domain(ctx):
    server, agents = machines()
    hosts_of({}, changed = True)
    out = domain(server, agents, NODE, settings("example.org", entries = [WEB]))
    assert.eq(out, {"a1": "spiffe://example.org/spire/agent/lxd_iid/lxd/u1", "a2": "spiffe://example.org/spire/agent/lxd_iid/lxd/u2"})
    for c in mock.calls("file.download"):
        assert.contains(c.args["url"], "/v1.16.1/spire-1.16.1-linux-amd64-musl.tar.gz")
        assert.eq(c.args["sha256"], RELEASES["1.16.1"]["amd64"])
    f = files()
    conf = json.decode(f[("s1", "/etc/spire/server/server.conf")])
    assert.eq((conf["server"]["trust_domain"], conf["server"]["agent_ttl"]), ("example.org", "1h"))
    assert.eq(conf["plugins"]["NodeAttestor"][0]["lxd_iid"], {"plugin_cmd": "/usr/bin/lxd-server-plugin", "plugin_checksum": "c0ffee", "plugin_data": {"proof_mode": "file_pull"}})
    assert.true("UpstreamAuthority" not in conf["plugins"])
    assert.contains(f[("s1", "/etc/systemd/system/spire-server.service")], "User=spire\n")
    agent = json.decode(f[("a1", "/etc/spire/agent/agent.conf")])
    assert.eq((agent["agent"]["server_address"], agent["agent"]["trust_bundle_path"]), ("10.0.0.1", "/etc/spire/agent/bundle.pem"))
    assert.true("insecure_bootstrap" not in agent["agent"])
    assert.eq(f[("a1", "/etc/spire/agent/bundle.pem")], "BUNDLE")
    assert.contains(f[("a1", "/etc/systemd/system/spire-agent.service")], "After=network-online.target lxd-agent.service\n")
    sent = [c.args["args"] for c in mock.calls("cmd.sh") if (c.args.get("src") or "").endswith("entry.sh")]
    assert.eq([a[1] for a in sent], ["create", "create"])
    assert.eq(sent[0][2:], ["-entryID", "sidera.nodes", "-x509SVIDTTL", "0", "-spiffeID", "spiffe://example.org/nodes", "-parentID", "spiffe://example.org/spire/server", "-selector", "lxd_iid:project:p"])
    assert.eq(sent[1][2:], ["-entryID", "sidera.web", "-x509SVIDTTL", "600", "-spiffeID", "spiffe://example.org/web", "-parentID", "spiffe://example.org/nodes", "-selector", "unix:user:www-data", "-dns", "web.example.org"])

def test_workers(ctx):
    server, agents = machines()
    hosts_of({}, changed = True)
    domain(server, agents, NODE, settings("example.org", workers = ["a2"]))
    asked = [c.host for c in mock.calls("cmd.query") if (c.args.get("src") or "").endswith("/attests.sh")]
    assert.eq(asked, ["a2"])
    f = files()
    attestors = lambda name: json.decode(f[(name, "/etc/spire/agent/agent.conf")])["plugins"]["WorkloadAttestor"]
    assert.eq([a.keys() for a in attestors("a1")], [["unix"]])
    assert.eq(attestors("a2")[1], {"sidera": {"plugin_cmd": "/usr/bin/sidera", "plugin_args": ["serve", "--attest", "/run/sidera/attest.sock"]}})

def test_a_worker_without_an_agent(ctx):
    server, agents = machines()
    hosts_of({}, changed = True)
    assert.fails(lambda: domain(server, agents, NODE, settings("example.org", workers = ["a3"])), "worker a3 has no agent")
    nothing_changed()

def test_a_second_run(ctx):
    server, agents = machines()
    hosts_of(NOW, entries = ENTRIES, bundle = True)
    domain(server, agents, NODE, settings("example.org", entries = [WEB]))
    assert.eq((mock.calls("cmd.sh"), mock.calls("service.restart")), ([], []))
    # the server's CA may be another one by now: an agent that is well follows by itself
    assert.true(("a1", "/etc/spire/agent/bundle.pem") not in files())

def test_a_changed_entry(ctx):
    server, agents = machines()
    hosts_of(NOW, entries = ENTRIES, bundle = True)
    domain(server, agents, NODE, settings("example.org", entries = [dict(WEB, ttl = 60)]))
    assert.eq([c.args["args"][1:4] for c in mock.calls("cmd.sh")], [["update", "-entryID", "sidera.web"]])

def test_simulation_of_a_new_server(ctx):
    server, agents = machines()
    hosts_of({})
    assert.eq(domain(server, agents, NODE, settings("example.org")), {})

def test_an_agent_that_does_not_attest(ctx):
    server, agents = machines()
    hosts_of(NOW, entries = ENTRIES, known = [NODE.ids["a1"]], bundle = True)
    assert.fails(lambda: domain(server, agents, NODE, settings("example.org")), "no proof yet from the agents of a2")

def test_refusals_come_first(ctx):
    server, agents = machines()
    hosts_of(dict(NOW, a2 = "1.17.0"))
    assert.fails(lambda: domain(server, agents, NODE, settings("example.org")), "a2 has 1.17.0, newer than 1.16.1: a downgrade is refused")
    hosts_of({}, family = "alpine")
    assert.fails(lambda: domain(server, agents, NODE, settings("example.org")), "supported are the families debian")
    assert.fails(lambda: domain(server, [], NODE, settings("example.org")), "no host for an agent")
    nothing_changed()

def test_allowed(ctx):
    server, agents = machines()
    h = agents[0]
    for have in ["", "1.15.5", "1.16.0", "1.16.1"]:
        allowed(h, have, "1.16.1")
    for have in ["1.14.9", "0.16.1"]:
        assert.fails(lambda: allowed(h, have, "1.16.1"), "one minor version at a time")

def test_settings(ctx):
    for name in ["", "Example.org", "a b", "x/y"]:
        assert.fails(lambda: settings(name), "trust_domain")
    assert.fails(lambda: settings("example.org", version = "1.2.3"), "this module knows 1.15.5")

def test_entries(ctx):
    ok = entries_of([{"path": "/a/b", "selectors": ["unix:uid:0"]}])[0]
    assert.eq((ok.path, ok.dns, ok.ttl), ("/a/b", [], 0))
    s = ["unix:uid:0"]
    for data, want in [
        ({"path": "/a"}, "want a list"),
        ([{"path": "a", "selectors": s}], "want one such as /web/shop"),
        ([{"path": "/a//b", "selectors": s}], "want one such as"),
        ([{"path": "/a/../b", "selectors": s}], "want one such as"),
        ([{"path": "/nodes", "selectors": s}], "is taken"),
        ([{"path": "/spire/server", "selectors": s}], "is taken"),
        ([{"path": "/a", "selectors": s}, {"path": "/a", "selectors": s}], "number 2: path /a is taken"),
        ([{"path": "/a", "selectors": []}], "selectors: want a list"),
        ([{"path": "/a", "selectors": ["unix"]}], "selectors: want a list"),
        ([{"path": "/a", "selectors": s, "tll": 1}], "unknown field tll"),
        ([{"path": "/a", "selectors": s, "ttl": "1h"}], "ttl: want seconds"),
        ([{"path": "/a", "selectors": s, "host": 7}], "host: want the name"),
        ([{"path": "/a", "selectors": s, "dns": "x"}], "dns: want a list"),
        ([7], "want path and selectors"),
    ]:
        assert.fails(lambda: entries_of(data), want)

def test_upstream(ctx):
    server, agents = machines()
    hosts_of(NOW, entries = ENTRIES, bundle = True)
    domain(server, agents, NODE, settings("example.org", upstream = {"disk": {"cert_file_path": "/x"}}))
    assert.eq(json.decode(files()[("s1", "/etc/spire/server/server.conf")])["plugins"]["UpstreamAuthority"], [{"disk": {"plugin_data": {"cert_file_path": "/x"}}}])

def test_x509pop(ctx):
    server, agents = machines()
    hosts_of(NOW)
    mock.op("local.write")
    mock.op("local.ca", returns = {"certificate": "CA"})
    mock.op("local.certificate", answer = lambda c: {"returns": {"certificate": "CERT " + c.args["name"]}})
    node = x509pop(server, agents, "example.org")
    assert.eq((node.ids["a1"], node.selectors, node.server_cmd), ("/spire/agent/x509pop/a1", ["x509pop:ca:fingerprint:abcd"], ""))
    assert.eq(files()[("s1", "/etc/spire/server/agents-ca.pem")], "CA")

ISSUER = "https://spire.example.org:8443"

def test_an_entry_of_one_host(ctx):
    server, agents = machines()
    hosts_of(NOW, entries = ENTRIES, bundle = True)
    ann = {"path": "/controller/a2/ann", "selectors": ["unix:user:ann", "unix:path:/usr/bin/sidera"], "host": "a2"}
    domain(server, agents, NODE, settings("example.org", entries = [WEB, ann]))
    sent = [c.args["args"] for c in mock.calls("cmd.sh")]
    assert.eq(len(sent), 1)
    assert.eq(sent[0][sent[0].index("-parentID") + 1], "spiffe://example.org/spire/agent/lxd_iid/lxd/u2")
    have = ENTRIES + [entry("sidera.controller.a2.ann", ann["path"], NODE.ids["a2"], ann["selectors"])]
    hosts_of(NOW, entries = have, bundle = True)
    domain(server, agents, NODE, settings("example.org", entries = [WEB, ann]))
    assert.eq(len(mock.calls("cmd.sh")), 1)

def test_an_entry_of_a_host_without_agent(ctx):
    server, agents = machines()
    hosts_of(NOW, entries = ENTRIES, bundle = True)
    assert.fails(lambda: domain(server, agents, NODE, settings("example.org", entries = [dict(WEB, host = "s1")])), "entry /web: host s1 has no agent of this domain")
    nothing_changed()

def test_issuer(ctx):
    assert.eq(address_of(ISSUER), ("spire.example.org", 8443))
    for bad in ["http://a:8443", "https://a", "https://a:443", "https://a:99999", "https://a:x", "https://:8443", "https://a:8443/x", "https://A:8443", "a:8443"]:
        assert.fails(lambda: settings("example.org", issuer = bad), "want one such as https://spire.example.org:8443")
    server, agents = machines()
    hosts_of(NOW, entries = ENTRIES, bundle = True)
    domain(server, agents, NODE, settings("example.org"))
    assert.true("jwt_issuer" not in json.decode(files()[("s1", "/etc/spire/server/server.conf")])["server"])
    domain(server, agents, NODE, settings("example.org", issuer = ISSUER))
    assert.eq(json.decode(files()[("s1", "/etc/spire/server/server.conf")])["server"]["jwt_issuer"], ISSUER)

def test_discovery(ctx):
    server, agents = machines()
    s = settings("example.org", issuer = ISSUER)
    hosts_of(NOW, entries = ENTRIES, changed = True)
    mock.op("local.write")
    mock.op("local.ca", returns = {"certificate": "CA"})
    mock.op("local.certificate", answer = lambda c: {"returns": {"certificate": "CERT"}})
    assert.eq(discovery(server, agents[0], NODE, s), "CA")
    conf = json.decode(files()[("a1", "/etc/spire/oidc/%s.conf" % PROVIDER)])
    assert.eq((conf["domains"], conf["jwt_issuer"], conf["serving_cert_file"][0]["addr"]), (["spire.example.org"], ISSUER, ":8443"))
    # never the socket of the server, which can issue any identity
    assert.eq(conf["workload_api"], [{"socket_path": "/run/spire/agent/public/api.sock", "trust_domain": "example.org"}])
    assert.true("server_api" not in conf)
    assert.contains(files()[("a1", "/etc/systemd/system/%s.service" % PROVIDER)], "User=spire-oidc\n")
    assert.eq(mock.calls("local.certificate")[0].args["names"], ["spire.example.org"])
    assert.eq([c.args["sha256"] for c in mock.calls("file.download")], [EXTRAS["1.16.1"]["amd64"]])
    sent = [c.args["args"] for c in mock.calls("cmd.sh") if (c.args.get("src") or "").endswith("entry.sh")]
    assert.contains(sent[0], "unix:user:spire-oidc")
    assert.contains(sent[0], "spiffe://example.org" + NODE.ids["a1"])

def test_discovery_refuses(ctx):
    server, agents = machines()
    s = settings("example.org", issuer = ISSUER)
    hosts_of(NOW)
    assert.fails(lambda: discovery(server, agents[0], NODE, settings("example.org")), "needs settings(issuer")
    assert.fails(lambda: discovery(server, server, NODE, s), "s1: the provider goes on the host of an agent")
    nothing_changed()

def test_upgrade_and_removal_of_the_provider(ctx):
    server, agents = machines()
    conf = {"jwt_issuer": ISSUER, "server": {"trust_domain": "example.org"}}
    hosts_of({"s1": "1.15.5", "a1": "1.15.5", "a2": "1.15.5"}, changed = True, provider = {"a2": "1.15.5"}, conf = conf)
    upgrade(server, agents, "1.16.1")
    assert.eq([(c.host, c.args["name"]) for c in mock.calls("service.restart")][3:], [("a2", PROVIDER)])
    hosts_of(NOW, provider = {"a2": "1.16.1"}, conf = conf)
    assert.eq(status(server, agents)["discovery"], {"a2": {"version": "1.16.1", "ready": True}})
    hosts_of(NOW, provider = {"a2": "1.16.1"}, conf = conf, serving = False)
    assert.eq(status(server, agents)["discovery"]["a2"]["ready"], False)
    uninstall(server, agents, data = True, confirm = "example.org")
    gone = [(c.host, c.args["path"]) for c in mock.calls("file.absent")]
    for want in ["/usr/local/bin/" + PROVIDER, "/etc/spire/oidc"]:
        assert.contains(gone, ("a2", want))
        assert.true(("a1", want) not in gone)

def test_upgrade(ctx):
    server, agents = machines()
    hosts_of({"s1": "1.15.5", "a1": "1.15.5", "a2": "1.15.5"}, changed = True)
    assert.eq(upgrade(server, agents, "1.16.1"), {"s1": "1.15.5", "a1": "1.15.5", "a2": "1.15.5"})
    assert.eq([(c.host, c.args["name"]) for c in mock.calls("service.restart")], [("s1", "spire-server"), ("a1", "spire-agent"), ("a2", "spire-agent")])

def test_upgrade_goes_on(ctx):
    server, agents = machines()
    # a2 has the new release and still runs the old one
    hosts_of(NOW, runs = {"a2": "1.15.5"})
    upgrade(server, agents, "1.16.1")
    assert.eq([c.host for c in mock.calls("service.restart")], ["a2"])

def test_upgrade_refuses(ctx):
    server, agents = machines()
    hosts_of(dict(NOW, a1 = ""))
    assert.fails(lambda: upgrade(server, agents, "1.16.1"), "a1 has no spire-agent")
    assert.fails(lambda: upgrade(server, agents, "2.0.0"), "this module knows")
    hosts_of({"s1": "1.15.5", "a1": "1.15.5", "a2": "1.15.5"}, ready = False)
    assert.fails(lambda: upgrade(server, agents, "1.16.1"), "not ready")
    nothing_changed()

def test_status(ctx):
    server, agents = machines()
    hosts_of(NOW, conf = {"server": {"trust_domain": "example.org"}})
    out = status(server, agents)
    assert.eq((out["trust_domain"], out["server"], out["agents"]["a2"]), ("example.org", {"version": "1.16.1", "ready": True}, {"version": "1.16.1", "ready": True}))
    assert.eq(out["attested"]["spiffe://example.org/spire/agent/lxd_iid/lxd/u1"], {"selectors": ["t:v"], "expires": 99, "banned": False})
    hosts_of({}, ready = False)
    assert.eq(status(server, agents)["attested"], {})
    nothing_changed()

def test_uninstall(ctx):
    server, agents = machines()
    conf = {"server": {"trust_domain": "example.org"}}
    hosts_of(NOW, conf = conf)
    assert.fails(lambda: uninstall(server, agents, data = True, confirm = "x"), 'give confirm = "example.org"')
    nothing_changed()
    uninstall(server, agents)
    gone = [(c.host, c.args["path"]) for c in mock.calls("file.absent")]
    for want in [("s1", "/usr/local/bin/spire-server"), ("a1", "/usr/local/bin/spire-agent"), ("a1", "/opt/spire-1.15.5"), ("s1", "/var/cache/spire")]:
        assert.contains(gone, want)
    assert.eq([g for g in gone if "/var/lib" in g[1] or g[1].startswith("/etc/spire")], [])
    uninstall(server, agents, data = True, confirm = "example.org")
    gone = [(c.host, c.args["path"]) for c in mock.calls("file.absent")]
    for want in [("s1", "/var/lib/spire/server"), ("a2", "/etc/spire/agent"), ("a2", "/var/lib/spire/agent")]:
        assert.contains(gone, want)
