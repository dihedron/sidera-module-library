"""Tests of base/base.star against mocked operations.

sidera course test base
"""

load("//base/base.star", "locale", "time_servers", "timezone")

def a():
    """The host."""
    return host("a", address = "10.0.0.1")

def world(family = "debian", clock = "", changed = False, installed = False):
    """A host of a family, what sets its clock, and whether anything differs."""
    mock.op("facts.gather", returns = {"os": {"family": family, "id": family, "version": "1", "name": family, "kernel": "Linux", "release": "1", "arch": "x86_64", "hostname": "a"}})
    mock.op("cmd.query", returns = {"stdout": clock})
    mock.op("cmd.ensure", changed = changed)
    mock.op("pkg.package", changed = installed)

def last():
    """The last script, by its name, with its arguments."""
    c = mock.calls("cmd.ensure")[-1].args
    return [c["src"].removeprefix("base/scripts/")] + c["args"]

def packages():
    """The packages asked for, call by call."""
    return [c.args.get("names") or [c.args["name"]] for c in mock.calls("pkg.package")]

def test_timezone(ctx):
    world(changed = True)
    for zone in ["UTC", "Europe/Rome", "Etc/GMT+1", "America/Argentina/Buenos_Aires"]:
        assert.true(timezone(a(), zone))
        assert.eq(last(), ["timezone.sh", zone])
    for zone in ["", "../../etc/passwd", "/etc/passwd", "Europe/", "Europe/../x", "a b", "UTC\n"]:
        assert.fails(lambda: timezone(a(), zone), "Europe/Rome")

def test_locale_debian(ctx):
    world()
    assert.true(not locale(a(), "it_IT.UTF-8", others = ["en_US.UTF-8"]))
    assert.eq(packages(), [["locales"]])
    assert.eq(last(), ["locale.sh", "it_IT.UTF-8", "en_US.UTF-8"])

def test_locale_redhat(ctx):
    world("redhat", installed = True)
    assert.true(locale(a(), "it_IT.UTF-8", others = ["en_US.UTF-8", "C.UTF-8"]))
    assert.eq(packages(), [["glibc-langpack-it", "glibc-langpack-en"]])
    locale(a(), "C.UTF-8")
    assert.eq(len(packages()), 1)

def test_locale_refuses(ctx):
    world("alpine")
    assert.fails(lambda: locale(a(), "it_IT.UTF-8"), "only parts of a locale")
    world("suse")
    assert.fails(lambda: locale(a(), "it_IT.UTF-8"), "not for suse")
    for name in ["", "it_IT", "it_IT.ISO-8859-1", "it_IT.UTF-8\nLC_ALL=C", "POSIX"]:
        assert.fails(lambda: locale(a(), name), "such as it_IT.UTF-8")

def test_clock(ctx):
    for clock, script in [
        ("", "chrony.sh"),
        ("chrony", "chrony.sh"),
        ("chrony timesyncd", "chrony.sh"),
        ("chrony chrony-runs", "chrony.sh"),
        ("timesyncd", "timesyncd.sh"),
        ("timesyncd timesyncd-runs", "timesyncd.sh"),
        ("chrony timesyncd timesyncd-runs", "timesyncd.sh"),
    ]:
        world(clock = clock)
        time_servers(a(), ["ntp.example.com"])
        assert.eq((clock, last()[0]), (clock, script))
    assert.eq(packages(), [["chrony"]])

def test_chrony(ctx):
    world(clock = "chrony", changed = True)
    assert.true(time_servers(a(), ["ntp1.example.com", "2001:db8::1"]))
    assert.eq(last(), ["chrony.sh", "no", "", "ntp1.example.com", "2001:db8::1"])
    time_servers(a(), ["ntp1.example.com"], keep = True, nts = True)
    assert.eq(last(), ["chrony.sh", "yes", " nts", "ntp1.example.com"])

def test_time_servers_refuses(ctx):
    for clock, message in [
        ("container chrony", "is a container"),
        ("chrony chrony-runs timesyncd timesyncd-runs", "both set the clock"),
        ("chrony ntpd-runs", "does not know"),
    ]:
        world(clock = clock)
        assert.fails(lambda: time_servers(a(), ["ntp.example.com"]), message)
    world(clock = "timesyncd-runs")
    for given in [{"keep": True}, {"nts": True}]:
        assert.fails(lambda: time_servers(a(), ["ntp.example.com"], **given), "install chrony")
    for servers in [[], [""], ["a b"], ["ntp.example.com iburst"], ["a\nb"], ["#x"]]:
        assert.fails(lambda: time_servers(a(), servers), "server")
    assert.eq(mock.calls("cmd.ensure"), [])
