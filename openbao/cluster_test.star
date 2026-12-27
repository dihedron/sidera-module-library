"""Tests of openbao/cluster.star against mocked operations.

sidera course test openbao
"""

load("//openbao/cluster.star", "auth_method", "cluster", "init", "policy", "ready", "secrets_engine", "settings", "sha256_of", "unseal")

SUMS = "".join(["%s  openbao_2.7.4_%s.tar.gz\n" % (c * 64, b) for c, b in [("a", "linux_amd64"), ("b", "linux_arm64"), ("c", "freebsd_amd64"), ("d", "openbsd_amd64"), ("e", "netbsd_amd64")]])

def nodes(n = 3):
    return [host("bao%d" % i, address = "10.0.0.%d" % i) for i in range(1, n + 1)]

def config(hosts, **kw):
    return settings(ca = "CA", certs = {h.name: "CERT " + h.name for h in hosts}, keys = {h.name: secret("env:KEY_" + h.name) for h in hosts}, **kw)

def statuses(states):
    """bao status of each host: (initialized, sealed, is_self)."""
    def answer(c):
        i, s, a = states[c.host]
        return {"returns": {"stdout": json.encode({"initialized": i, "sealed": s, "is_self": a}), "exit_code": 2 if s else 0}}
    return answer

def system(family, arch = "x86_64", kernel = "Linux"):
    return {"returns": {"os": {"family": family, "id": family, "version": "1", "name": family, "kernel": kernel, "release": "6", "arch": arch, "hostname": "h"}}}

BSDS = {"bao1": system("freebsd", arch = "amd64", kernel = "FreeBSD"), "bao2": system("openbsd", arch = "amd64", kernel = "OpenBSD"), "bao3": system("netbsd", arch = "amd64", kernel = "NetBSD")}

def installed(states = {}, systems = {}, packaged = {}, have = "2.7.4", changed = [], other = False):
    """The hosts: how each member is by states, the release they have, and those in
    changed whose certificate is another one now. A member that restarts is sealed
    until the shares come. With other they trust another CA than the project's."""
    sealed = {}

    def restart(c):
        sealed[c.host] = True
        return {"changed": True}

    def ensure(c):
        if c.args["src"] == "openbao/scripts/unseal.sh":
            sealed[c.host] = False
        return {"changed": False}

    of = statuses(states) if states else lambda c: {"returns": {"stdout": "{\"initialized\": false, \"sealed\": true}"}}
    mock.op("facts.gather", answer = lambda c: systems.get(c.host, system("debian")))
    mock.op("http.get", returns = {"body": SUMS})

    def query(c):
        src = c.args["src"] or ""
        for end, out in [("/packaged.sh", packaged.get(c.host, "")), ("/installed.sh", have), ("/public.sh", "PUBLIC " + c.host), ("/other.sh", "OTHER" if other else "")]:
            if src.endswith(end):
                return {"returns": {"stdout": out}}
        if c.args["script"] == "command -v openssl":
            return {"returns": {"stdout": "", "exit_code": 0}}
        if states and sealed.get(c.host):
            return {"returns": {"stdout": json.encode({"initialized": True, "sealed": True, "is_self": False}), "exit_code": 2}}
        return of(c)

    mock.op("cmd.query", answer = query)
    mock.op("local.ca", returns = {"certificate": "OWN CA"})
    mock.op("local.write")
    mock.op("local.certificate", answer = lambda c: {"returns": {"certificate": "OWN " + c.args["name"]}})
    for op in ["file.directory", "file.download", "pkg.package", "user.group", "user.user", "service.service"]:
        mock.op(op)
    mock.op("cmd.ensure", answer = ensure)
    mock.op("service.restart", answer = restart)
    mock.op("file.content", answer = lambda c: {"changed": c.host in changed and c.args["path"].endswith("tls.crt")})

WHOLE = {"bao1": (True, False, True), "bao2": (True, False, False), "bao3": (True, False, False)}

def restarts():
    return [c.host for c in mock.calls("service.restart")]

def test_a_cluster_that_serves_goes_on(ctx):
    # one member after another, the active one last, each unsealed before the next
    hosts = nodes()
    installed(WHOLE, changed = ["bao1", "bao2", "bao3"])
    cluster(hosts, config(hosts), [secret("env:K1")])
    # restarted() goes on only when all are open again, so each was unsealed in between
    assert.eq(restarts(), ["bao2", "bao3", "bao1"])
    assert.eq([c.host for c in mock.calls("cmd.ensure") if c.args["src"] == "openbao/scripts/unseal.sh"], ["bao2", "bao3", "bao1"])

def test_waits_for_people(ctx):
    # nobody unseals bao2: the others are not touched
    hosts = nodes()
    installed(WHOLE, changed = ["bao1", "bao2", "bao3"])
    assert.fails(lambda: cluster(hosts, config(hosts)), "openbao: bao2: sealed")
    assert.eq(restarts(), ["bao2"])
    assert.eq([c.host for c in mock.calls("file.content") if c.args["path"].endswith("tls.crt")], ["bao2"])

def test_own_certificates(ctx):
    hosts = nodes()
    installed()
    cluster(hosts, settings(cluster_name = "vault"))
    assert.eq([c.args["args"] for c in mock.calls("cmd.ensure") if c.args["src"] == "certs/scripts/key.sh"], [["/opt/openbao/tls/tls.key", "openbao", "openbao", "0600"]] * 3)
    files = {(c.host, c.args["path"]): c.args for c in mock.calls("file.content")}
    assert.eq(files[("bao2", "/opt/openbao/tls/tls.crt")]["data"], "OWN bao2")
    assert.eq(files[("bao2", "/opt/openbao/tls/ca.crt")]["data"], "OWN CA")
    assert.true(("bao2", "/opt/openbao/tls/tls.key") not in files)

def test_another_ca(ctx):
    installed(other = True)
    assert.fails(lambda: cluster(nodes(), settings()), "bao1")
    assert.eq(mock.calls("file.content"), [])

def test_no_downgrade(ctx):
    hosts = nodes()
    installed(have = "2.8.0")
    assert.fails(lambda: cluster(hosts, config(hosts)), "bao1 has 2.8.0, newer than 2.7.4")
    assert.eq(mock.calls("cmd.ensure"), [])

def test_sha256_of(ctx):
    assert.eq(sha256_of(SUMS, "openbao_2.7.4_linux_amd64.tar.gz"), "a" * 64)
    assert.fails(lambda: sha256_of(SUMS, "nope.deb"), "no published SHA-256")

def test_cluster(ctx):
    installed()
    mock.op("file.content", changed = True)
    hosts = nodes()
    cluster(hosts, config(hosts, cluster_name = "vault"))
    assert.eq([c.args["sha256"] for c in mock.calls("file.download")], ["a" * 64] * 3)
    hcl = {c.host: c.args["data"] for c in mock.calls("file.content") if c.args["path"] == "/etc/openbao/openbao.hcl"}
    assert.contains(hcl["bao2"], 'node_id = "bao2"')
    assert.contains(hcl["bao2"], 'api_addr      = "https://10.0.0.2:8200"')
    assert.contains(hcl["bao2"], 'leader_api_addr     = "https://10.0.0.1:8200"')
    assert.contains(hcl["bao2"], 'leader_api_addr     = "https://10.0.0.3:8200"')
    assert.true("https://10.0.0.2:8200\"\n    leader_ca" not in hcl["bao2"])
    assert.contains(hcl["bao1"], 'cluster_name  = "vault"')
    assert.eq(len(mock.calls("service.restart")), 3)
    assert.fails(lambda: cluster(nodes(2), config(nodes(2))), "a cluster has 3 or 5")
    assert.fails(lambda: cluster(nodes(), config(nodes(1))), "no certificate or key")

def test_mixed_systems(ctx):
    installed(systems = {"bao1": system("redhat"), "bao2": system("debian", arch = "aarch64"), "bao3": system("alpine")})
    hosts = nodes()
    cluster(hosts, config(hosts))
    # one version everywhere, each host with the build for its processor
    assert.eq([(c.host, c.args["url"].split("/")[-1], c.args["sha256"][0]) for c in mock.calls("file.download")], [
        ("bao1", "openbao_2.7.4_linux_amd64.tar.gz", "a"),
        ("bao2", "openbao_2.7.4_linux_arm64.tar.gz", "b"),
        ("bao3", "openbao_2.7.4_linux_amd64.tar.gz", "a"),
    ])
    services = {c.host: c.args["path"] for c in mock.calls("file.content") if c.args["path"].startswith("/etc/systemd/") or c.args["path"].startswith("/etc/init.d/")}
    assert.eq(services, {"bao1": "/etc/systemd/system/openbao.service", "bao2": "/etc/systemd/system/openbao.service", "bao3": "/etc/init.d/openbao"})
    assert.eq({c.host: c.args["shell"] for c in mock.calls("user.user")}, {"bao1": "/sbin/nologin", "bao2": "/usr/sbin/nologin", "bao3": "/sbin/nologin"})

def test_bsds(ctx):
    installed(systems = BSDS)
    hosts = nodes()
    cluster(hosts, config(hosts))
    assert.eq([c.args["url"].split("/")[-1] for c in mock.calls("file.download")], ["openbao_2.7.4_%s_amd64.tar.gz" % b for b in ["freebsd", "openbsd", "netbsd"]])
    # tar is the system's own, and root's group is wheel
    assert.eq([c.args["name"] for c in mock.calls("pkg.package")], ["curl"] * 3)
    assert.eq(sorted({c.args["group"]: True for c in mock.calls("file.directory") if c.args["owner"] == "root"}.keys()), ["openbao", "wheel"])
    files = {(c.host, c.args["path"]): c.args["mode"] for c in mock.calls("file.content") if "openbao/" not in c.args["path"]}
    assert.eq(files, {("bao1", "/usr/local/etc/rc.d/openbao"): "0755", ("bao2", "/etc/login.conf.d/openbao"): "0644", ("bao2", "/etc/rc.d/openbao"): "0755", ("bao3", "/etc/rc.d/openbao"): "0755"})

def test_nothing_changes_when_one_host_is_refused(ctx):
    hosts = nodes()
    installed(systems = {"bao3": system("suse")})
    assert.fails(lambda: cluster(hosts, config(hosts)), "openbao: bao3 runs suse")
    installed(packaged = {"bao2": "/usr/bin/bao\n"})
    assert.fails(lambda: cluster(hosts, config(hosts)), "openbao: bao2 (/usr/bin/bao): OpenBao is installed from a package")
    for op in ["pkg.package", "user.user", "file.directory", "file.download", "cmd.ensure"]:
        assert.eq(mock.calls(op), [], op)

def test_directories_of_root(ctx):
    installed()
    hosts = nodes()
    cluster(hosts, config(hosts))
    # root writes in them only once they are root's
    dirs = {c.args["path"]: c.args for c in mock.calls("file.directory") if c.host == "bao1"}
    for d in ["/opt/openbao", "/opt/openbao/tls", "/etc/openbao"]:
        assert.eq(dirs[d].get("owner"), "root", d)
    assert.eq(dirs["/opt/openbao/tls"]["mode"], "0755")  # the CA, for status() as any user
    assert.eq(dirs["/etc/openbao"]["group"], "openbao")
    assert.eq(dirs["/opt/openbao/data"]["owner"], "openbao")

def test_init(ctx):
    installed()
    mock.op("cmd.query", returns = {"stdout": "{\"unseal_keys_b64\": [\"enc\"]}"})
    out = init(host("bao1"), ["k1", "k2", "k3"], "root", threshold = 2)
    assert.eq(json.decode(out)["unseal_keys_b64"], ["enc"])
    e = mock.calls("cmd.ensure")[0]
    assert.eq(e.args["args"], ["3", "2", "/etc/openbao/init/result.json",
                               "/etc/openbao/init/share-1.b64,/etc/openbao/init/share-2.b64,/etc/openbao/init/share-3.b64", "/etc/openbao/init/root.b64"])
    assert.fails(lambda: init(host("bao1"), ["k1"], "root", threshold = 2), "a threshold of 2 with 1 key shares")

def test_unseal(ctx):
    installed({"bao1": (True, True, False), "bao2": (True, True, False), "bao3": (True, True, False)})
    unseal(nodes(), [secret("env:K1"), secret("env:K2")])
    calls = mock.calls("cmd.ensure")
    assert.eq([c.host for c in calls], ["bao1", "bao2", "bao3"])
    assert.eq(sorted(calls[0].args["secret_env"].keys()), ["KEY_1", "KEY_2"])
    assert.eq(calls[0].args["args"], ["2"])

def test_unseal_waits_for_the_join(ctx):
    # a member joins once the first is unsealed; until then it refuses the shares
    installed({"bao1": (True, True, False), "bao2": (False, True, False), "bao3": (True, True, False)})
    assert.fails(lambda: unseal(nodes(), [secret("env:K1")]), "bao2 has not joined the cluster yet")
    assert.eq([c.host for c in mock.calls("cmd.ensure")], ["bao1"])

def test_ready(ctx):
    installed({"bao1": (True, False, False), "bao2": (True, False, True), "bao3": (True, False, False)})
    assert.eq(ready(nodes()), "bao2")

def test_not_ready(ctx):
    installed({"bao1": (True, False, True), "bao2": (True, True, False), "bao3": (True, False, False)})
    assert.fails(lambda: ready(nodes()), "bao2 is not initialized and unsealed")

def test_management(ctx):
    installed()
    t = secret("env:TOKEN")
    policy(host("bao1"), t, "app", "path \"kv/*\" { capabilities = [\"read\"] }")
    secrets_engine(host("bao1"), t, "kv", "kv-v2")
    auth_method(host("bao1"), t, "approle", "approle")
    calls = mock.calls("cmd.ensure")
    assert.eq([c.args["src"] for c in calls], ["openbao/scripts/policy.sh", "openbao/scripts/enable.sh", "openbao/scripts/enable.sh"])
    assert.eq(calls[0].args["env"]["POLICY"], "path \"kv/*\" { capabilities = [\"read\"] }")
    assert.eq([c.args["args"] for c in calls[1:]], [["secrets", "kv", "kv-v2"], ["auth", "approle", "approle"]])
    assert.eq(sorted(calls[2].args["secret_env"].keys()), ["BAO_TOKEN"])
