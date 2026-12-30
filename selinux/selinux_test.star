"""Tests of selinux/selinux.star against mocked operations.

sidera course test selinux
"""

load("//selinux/selinux.star", "boolean", "context", "no_context", "no_port", "port")

def a():
    return host("a", address = "10.0.0.1")

def world(on = 0, changed = True, tool = False):
    """A host: how selinuxenabled ends, whether anything differs, and whether the
    package with semanage is missing."""
    mock.op("cmd.query", returns = {"exit_code": on, "stdout": ""})
    mock.op("pkg.package", changed = tool)
    mock.op("cmd.ensure", changed = changed)

def ran():
    """The scripts that ran if needed, with their arguments."""
    return [(c.args["src"].split("/")[-1], c.args["args"]) for c in mock.calls("cmd.ensure")]

def test_boolean(ctx):
    world()
    assert.true(boolean(a(), "httpd_can_network_connect", True))
    boolean(a(), "httpd_can_network_connect", False)
    assert.eq(ran(), [("boolean.sh", ["httpd_can_network_connect", "on"]), ("boolean.sh", ["httpd_can_network_connect", "off"])])
    assert.fails(lambda: boolean(a(), "httpd-x", True), "boolean")
    assert.fails(lambda: boolean(a(), "httpd_x", "on"), "True or False")

def test_context(ctx):
    for pattern, base in [
        ("/srv/www(/.*)?", "/srv/www"),
        ("/srv/www", "/srv/www"),
        ("/srv/www/", "/srv/www"),
        ("/srv/data/app[0-9]+(/.*)?", "/srv/data"),
        ("/srv/data/app-(a|b)/x", "/srv/data"),
        ("/srv/www/index\\.html", "/srv/www"),
        ("/srv/data/.*\\.log", "/srv/data"),
    ]:
        world()
        assert.true(context(a(), pattern, "httpd_sys_content_t"))
        assert.eq(ran()[-1], ("context.sh", [pattern, "httpd_sys_content_t", base]))
    no_context(a(), "/srv/www(/.*)?")
    assert.eq(ran()[-1], ("context.sh", ["/srv/www(/.*)?", "", "/srv/www"]))

def test_context_refuses(ctx):
    world()
    for pattern in ["/.*", "/srv(/.*)?", "/srv", "/srv/app[0-9]+", "/(srv|var)/www", "srv/www", "/srv/../etc(/.*)?", "/srv//x", "/srv/w w", "/srv/$(id)", ""]:
        assert.fails(lambda: context(a(), pattern, "httpd_sys_content_t"), "pattern")
        assert.fails(lambda: no_context(a(), pattern), "pattern")
    assert.fails(lambda: context(a(), "/srv/www", "httpd_sys_content"), "type")
    assert.eq(mock.calls("cmd.ensure"), [])

def test_port(ctx):
    world()
    port(a(), 8444, "http_port_t")
    port(a(), 53, "dns_port_t", protocol = "udp", replace = True)
    assert.true(no_port(a(), 8444))
    assert.eq(ran(), [("port.sh", ["tcp", "8444", "http_port_t", "no"]), ("port.sh", ["udp", "53", "dns_port_t", "yes"]), ("port.sh", ["tcp", "8444", "", "no"])])
    for args, message in [((0, "http_port_t"), "1 to 65535"), (("80", "http_port_t"), "1 to 65535"), ((65536, "http_port_t"), "1 to 65535"), ((80, "http"), "type"), ((80, "http_port_t", "sctp"), "tcp or udp")]:
        assert.fails(lambda: port(a(), *args), message)

def test_a_host_without_selinux(ctx):
    for on in [1, 127]:
        world(on = on)
        assert.fails(lambda: port(a(), 8444, "http_port_t"), "SELinux is off")
        assert.eq(mock.calls("pkg.package"), [])

def test_changed(ctx):
    world(changed = False)
    assert.true(not boolean(a(), "httpd_can_network_connect", True))
    world(changed = False, tool = True)
    assert.true(boolean(a(), "httpd_can_network_connect", True))
