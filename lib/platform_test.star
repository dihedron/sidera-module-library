"""Tests of lib/platform.star against mocked operations.

sidera course test lib
"""

load("//lib/platform.star", "daemon", "platforms", "running")

def system(family, id, arch = "x86_64", version = "1"):
    return {"returns": {"os": {"family": family, "id": id, "version": version, "name": id + " " + version, "kernel": "Linux", "release": "6", "arch": arch, "hostname": "h"}}}

SYSTEMS = {
    "ubuntu": system("debian", "ubuntu"),
    "rocky": system("redhat", "rocky", arch = "aarch64", version = "9.7"),
    "alpine": system("alpine", "alpine"),
    "suse": system("suse", "opensuse-leap"),
    "old": system("debian", "debian", arch = "i686"),
}
ALL = ["debian", "redhat", "alpine"]

def of(*names):
    mock.op("facts.gather", answer = lambda c: SYSTEMS[c.host])
    hosts = [host(n, address = "10.0.0.1") for n in names]
    return hosts, platforms(hosts, ALL, "demo")

def test_platforms(ctx):
    _, ps = of("ubuntu", "rocky", "alpine")
    assert.eq([(n, ps[n].init, ps[n].arch) for n in sorted(ps)], [("alpine", "openrc", "amd64"), ("rocky", "systemd", "arm64"), ("ubuntu", "systemd", "amd64")])
    assert.eq(ps["rocky"].kernel, "linux")
    assert.eq(ps["rocky"].version, "9.7")

def test_unsupported_names_every_host(ctx):
    assert.fails(lambda: of("ubuntu", "suse", "old"), "demo: suse runs opensuse-leap 1; old has the processor i686")
    mock.op("facts.gather", answer = lambda c: SYSTEMS[c.host])
    assert.fails(lambda: platforms([host("alpine", address = "10.0.0.1")], ["debian", "redhat"], "patroni"), "alpine runs alpine 1")

def test_daemon(ctx):
    hosts, ps = of("ubuntu", "alpine")
    mock.op("file.content", changed = True)
    for h in hosts:
        assert.true(daemon(h, ps[h.name], "demo", description = "Demo", command = "/usr/local/bin/demo", args = ["serve", "--port=80", "a b"], user = "demo", run_dir = "demo",
                           env_file = "/etc/demo/demo.env", env = {"HEAP": "-Xmx1g"}, notify = True, nofile = 65536, after = ["db"]))
    unit, script = [c.args for c in mock.calls("file.content")]
    assert.eq((unit["path"], unit["mode"]), ("/etc/systemd/system/demo.service", "0644"))
    for line in ["ExecStart=/usr/local/bin/demo serve --port=80 \"a b\"\n", "RuntimeDirectory=demo\n", "Type=notify\n", "EnvironmentFile=/etc/demo/demo.env\n", "Environment=HEAP=-Xmx1g\n", "LimitNOFILE=65536\n", "After=network-online.target db.service\n"]:
        assert.contains(unit["data"], line)
    assert.eq((script["path"], script["mode"]), ("/etc/init.d/demo", "0755"))
    for line in ["#!/sbin/openrc-run\n", 'command_args="serve --port=80 \\"a b\\""\n', '--mode 0755 "/run/demo"\n', 'command_user="demo:demo"\n', "export HEAP=-Xmx1g\n", 'rc_ulimit="-c 0 -n 65536"\n', "after firewall db\n", 'done <"/etc/demo/demo.env"\n']:
        assert.contains(script["data"], line)
    assert.contains(unit["data"], "LimitCORE=0\nNoNewPrivileges=yes\nProtectSystem=full\n")
    assert.contains(script["data"], "respawn_max=0\nno_new_privs=yes\nrc_ulimit=")
    daemon(hosts[0], ps["ubuntu"], "demo", description = "Demo", command = "/bin/demo", user = "root", confined = True)
    assert.contains(mock.calls("file.content")[2].args["data"], "LimitCORE=0\n\n[Install]\n")

def test_daemon_refuses_what_an_init_expands(ctx):
    hosts, ps = of("alpine")
    for bad in ["$(id)", "a\tb", "%n", "`id`", "a;b", "\"", "a\nb"]:
        assert.fails(lambda: daemon(hosts[0], ps["alpine"], "demo", description = "Demo", command = "/bin/demo", args = [bad], user = "demo"), "may expand")

def test_running(ctx):
    hosts, ps = of("ubuntu", "alpine")
    mock.op("cmd.ensure")
    mock.op("service.service")
    mock.op("service.restart")
    assert.eq(running(hosts[0], ps["ubuntu"], "demo"), False)
    running(hosts[1], ps["alpine"], "demo", restart = True)
    assert.eq([c.args["daemon_reload"] for c in mock.calls("service.service") if c.args["enabled"]], [True, False])
    assert.eq([c.host for c in mock.calls("service.restart")], ["alpine"])
    # systemd must run the module's unit, not one of a package that it hides
    assert.eq([(c.host, c.args["src"], c.args["args"]) for c in mock.calls("cmd.ensure")], [("ubuntu", "lib/scripts/reload.sh", ["demo"])])

def test_running_does_not_restart_what_it_started(ctx):
    hosts, ps = of("ubuntu")
    mock.op("cmd.ensure")
    mock.op("service.service", changed = True)
    assert.true(running(hosts[0], ps["ubuntu"], "demo", restart = True), "it says that it started it")
