"""Tests of platform/platform.star against mocked operations.

sidera course test platform
"""

load("//platform/platform.star", "bash_scripts", "daemon", "numbers", "places", "platforms", "removed", "running")

def system(family, id, arch = "x86_64", version = "1", kernel = "Linux"):
    return {"returns": {"os": {"family": family, "id": id, "version": version, "name": id + " " + version, "kernel": kernel, "release": "6", "arch": arch, "hostname": "h"}}}

SYSTEMS = {
    "ubuntu": system("debian", "ubuntu"),
    "rocky": system("redhat", "rocky", arch = "aarch64", version = "9.7"),
    "alpine": system("alpine", "alpine"),
    "freebsd": system("freebsd", "freebsd", arch = "amd64", kernel = "FreeBSD"),
    "openbsd": system("openbsd", "openbsd", arch = "amd64", kernel = "OpenBSD"),
    "netbsd": system("netbsd", "netbsd", arch = "amd64", kernel = "NetBSD"),
    "suse": system("suse", "opensuse-leap"),
    "old": system("debian", "debian", arch = "i686"),
}
BSDS = ["freebsd", "openbsd", "netbsd"]
ALL = ["debian", "redhat", "alpine"] + BSDS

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

def test_a_daemon_of_root_on_the_bsds(ctx):
    # they have no group called root
    hosts, ps = of(*BSDS)
    mock.op("file.directory")
    mock.op("file.content")
    for h in hosts:
        daemon(h, ps[h.name], "demo", description = "Demo", command = "/bin/demo", user = "root", run_dir = "demo")
    for c in mock.calls("file.content"):
        assert.contains(c.args["data"], '-o "root" -g "wheel" "/var/run/demo"')

def test_daemon_on_the_bsds(ctx):
    hosts, ps = of(*BSDS)
    assert.eq([(ps[n].init, ps[n].kernel, ps[n].arch, ps[n].root_group) for n in BSDS], [(n, n, "amd64", "wheel") for n in BSDS])
    mock.op("file.directory")
    mock.op("file.content")
    for h in hosts:
        assert.eq(daemon(h, ps[h.name], "demo", description = "Demo", command = "/usr/local/bin/demo", args = ["serve", "a b"], user = "demo", run_dir = "demo",
                         env_file = "/etc/demo/demo.env", env = {"HEAP": "-Xmx1g"}, nofile = 65536, after = ["db"]), False)
    fb, login, ob, nb = [c.args for c in mock.calls("file.content")]
    assert.eq([fb["path"], login["path"], ob["path"], nb["path"]], ["/usr/local/etc/rc.d/demo", "/etc/login.conf.d/demo", "/etc/rc.d/demo", "/etc/rc.d/demo"])
    for line in ["REQUIRE: LOGIN NETWORKING db\n", ' -u demo /usr/bin/limits -c 0 /usr/local/bin/demo serve \\"a b\\""\n', '"/var/run/demo"\n', "export HEAP=-Xmx1g\n", '"${demo_enable:=NO}"\n', 'done <"/etc/demo/demo.env"\n']:
        assert.contains(fb["data"], line)
    assert.eq(login["data"], "demo:\\\n\t:openfiles=65536:\\\n\t:coredumpsize=0:\\\n\t:tc=daemon:\n")
    for line in ['daemon_flags=\'serve "a b"\'\n', 'daemon_user="demo"\n', "export HEAP=-Xmx1g; while", 'done <"/etc/demo/demo.env"; ', '"/var/run/demo"\n']:
        assert.contains(ob["data"], line)
    for line in ["REQUIRE: LOGIN NETWORKING db\n", "su -m \"demo\" -c '/usr/local/bin/demo serve \"a b\" </dev/null", "ulimit -n 65536\n", '"${demo:=NO}"\n', '"/var/run/demo"\n']:
        assert.contains(nb["data"], line)
    # rc.d makes shell variables of the name
    assert.fails(lambda: daemon(hosts[0], ps["freebsd"], "de-mo", description = "Demo", command = "/bin/demo", user = "demo"), "takes letters, digits and _")
    # a changed login class restarts the service too
    mock.op("file.content", answer = lambda c: {"changed": c.args["path"].startswith("/etc/login.conf.d/")})
    assert.true(daemon(hosts[1], ps["openbsd"], "demo", description = "Demo", command = "/bin/demo", user = "demo", nofile = 1024))

def test_a_script_as_a_daemon(ctx):
    hosts, ps = of("openbsd")
    mock.op("file.content")
    daemon(hosts[0], ps["openbsd"], "demo", description = "Demo", command = "/bin/demo.sh", user = "demo", process = "(/bin/sh /bin/demo.sh|/bin/java .*)")
    data = mock.calls("file.content")[0].args["data"]
    # rc.subr sets its own, so it comes after it
    assert.contains(data[data.find(". /etc/rc.d/rc.subr"):], "\npexp='(/bin/sh /bin/demo.sh|/bin/java .*)'\n")

def test_daemon_refuses_what_an_init_expands(ctx):
    hosts, ps = of("alpine")
    for bad in ["$(id)", "a\tb", "%n", "`id`", "a;b", "\"", "a\nb"]:
        assert.fails(lambda: daemon(hosts[0], ps["alpine"], "demo", description = "Demo", command = "/bin/demo", args = [bad], user = "demo"), "may expand")

def test_running(ctx):
    hosts, ps = of("ubuntu", "alpine")
    mock.op("service.service")
    mock.op("service.restart")
    assert.eq(running(hosts[0], ps["ubuntu"], "demo"), False)
    running(hosts[1], ps["alpine"], "demo", restart = True)
    assert.eq([c.args["daemon_reload"] for c in mock.calls("service.service") if c.args["enabled"]], [True, False])
    assert.eq([c.host for c in mock.calls("service.restart")], ["alpine"])

def test_running_does_not_restart_what_it_started(ctx):
    hosts, ps = of("ubuntu")
    mock.op("service.service", changed = True)
    assert.true(running(hosts[0], ps["ubuntu"], "demo", restart = True), "it says that it started it")

def test_what_a_bsd_lacks(ctx):
    mock.op("file.directory")
    mock.op("cmd.ensure")
    hosts, ps = of("ubuntu", "freebsd", "netbsd")
    for h in hosts:
        places(h, ps[h.name], ["/opt"])
        bash_scripts(h, ps[h.name], "/opt/x/bin")
    assert.eq([(c.host, c.args["group"]) for c in mock.calls("file.directory")], [("freebsd", "wheel"), ("netbsd", "wheel")])
    assert.eq([c.args["args"][1] for c in mock.calls("cmd.ensure")], ["/usr/local/bin/bash", "/usr/pkg/bin/bash"])

def test_removed(ctx):
    hosts, ps = of("ubuntu", "alpine", "openbsd")
    for op in ["service.service", "file.absent", "cmd.sh"]:
        mock.op(op)
    mock.op("file.stat", returns = {"exists": True})
    for h in hosts:
        assert.eq(removed(h, ps[h.name], "demo"), True)
    assert.eq([c.args["path"] for c in mock.calls("file.absent")], ["/etc/systemd/system/demo.service", "/etc/init.d/demo", "/etc/rc.d/demo", "/etc/login.conf.d/demo"])
    # only systemd has to be told
    assert.eq([c.host for c in mock.calls("cmd.sh")], ["ubuntu"])

    # a second time there is no service to stop
    mock.op("file.stat", returns = {"exists": False})
    assert.eq(removed(hosts[0], ps["ubuntu"], "demo"), False)
    assert.eq(len(mock.calls("service.service")), 3)

def test_numbers(ctx):
    assert.true(numbers("3.6.18") > numbers("3.6.5"))
    assert.fails(lambda: numbers("3.6.x"), "is not a version")
