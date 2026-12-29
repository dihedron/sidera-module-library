"""Tests of jobs/jobs.star against mocked operations.

sidera course test jobs
"""

load("//jobs/jobs.star", "job", "no_job")

def world(systemd = True, changed = False):
    """A host with systemd or with cron, and whether anything differs."""
    mock.op("cmd.query", returns = {"exit_code": 0 if systemd else 1})
    mock.op("cmd.ensure", changed = changed)
    mock.op("file.content", changed = changed)

def make(at = "30 2 * * *", argv = ["/bin/true"], **kw):
    return job(host("a", address = "10.0.0.1"), "backup", argv, at, **kw)

def scripts():
    """The scripts that ran if needed, with their arguments."""
    return [(c.args["src"], c.args["args"]) for c in mock.calls("cmd.ensure")]

def lines(suffix, *starts):
    """The lines of the last unit written that begin so."""
    data = [c.args["data"] for c in mock.calls("file.content") if c.args["path"].endswith(suffix)][-1]
    return [l for l in data.split("\n") if l.startswith(starts)]

def test_systemd(ctx):
    world(changed = True)
    assert.true(make(argv = ["/usr/local/bin/backup", "--all"], user = "backup", zone = "Europe/Rome", catch_up = True, jitter = "10m"))
    assert.eq([c.args["path"] for c in mock.calls("file.content")], ["/etc/systemd/system/sidera-job-backup.service", "/etc/systemd/system/sidera-job-backup.timer"])
    assert.eq(lines(".service", "User", "Exec"), ["User=backup", 'ExecStart="/usr/local/bin/backup" "--all"'])
    assert.eq(lines(".timer", "OnC", "Per", "Ran"), ["OnCalendar=*-*-* 02:30:00 Europe/Rome", "Persistent=true", "RandomizedDelaySec=10m"])
    assert.eq(scripts(), [("jobs/scripts/cron.sh", ["backup", ""]), ("jobs/scripts/timer.sh", ["present", "backup"])])
    world()
    assert.true(not make())
    assert.eq(lines(".timer", "OnC", "Per", "Ran"), ["OnCalendar=*-*-* 02:30:00"])

def test_cron(ctx):
    world(systemd = False, changed = True)
    assert.true(make(user = "backup"))
    assert.eq(scripts(), [("jobs/scripts/cron.sh", ["backup", "backup"])])
    assert.eq(mock.calls("file.content"), [])
    for given in [{"zone": "UTC"}, {"catch_up": True}, {"jitter": "5m"}]:
        assert.fails(lambda: make(**given), "need systemd")
    assert.fails(lambda: make(backend = "systemd"), "does not run systemd")

def test_cron_beside_systemd(ctx):
    world()
    make(backend = "cron")
    assert.eq(scripts(), [("jobs/scripts/timer.sh", ["absent", "backup"]), ("jobs/scripts/cron.sh", ["backup", "root"])])

# What the five fields become: for systemd, and for cron.
TIMES = {
    "* * * * *": ("*-*-* *:*:00", "* * * * *"),
    "*/15 8-18 * * mon-fri": ("Mon,Tue,Wed,Thu,Fri *-*-* 08,09,10,11,12,13,14,15,16,17,18:00,15,30,45:00", "0,15,30,45 8,9,10,11,12,13,14,15,16,17,18 * * 1,2,3,4,5"),
    "5 4 1,15 * *": ("*-*-01,15 04:05:00", "5 4 1,15 * *"),
    "0 0 29 feb *": ("*-02-29 00:00:00", "0 0 29 2 *"),
    "10-30/10,0 0 * JAN,12 0-6": ("*-01,12-* 00:00,10,20,30:00", "0,10,20,30 0 * 1,12 *"),
    "0 6 * * sun": ("Sun *-*-* 06:00:00", "0 6 * * 0"),
}

def test_times(ctx):
    for at, (calendar, cron) in TIMES.items():
        world()
        make(at)
        assert.eq(lines(".timer", "OnC"), ["OnCalendar=" + calendar])
        world(systemd = False)
        make(at)
        assert.eq(mock.calls("cmd.ensure")[-1].args["env"]["LINE"], cron + " '/bin/true'")

def test_no_times(ctx):
    world()
    for at, message in [
        ("", "five fields"),
        ("@daily", "five fields"),
        ("0 0 * * * *", "five fields"),
        ("60 0 * * *", "from 0 to 59"),
        ("0 24 * * *", "from 0 to 23"),
        ("0 0 0 * *", "from 1 to 31"),
        ("0 0 * 13 *", "from 1 to 12"),
        ("0 0 * * 7", "from 0 to 6"),
        ("0 0 * * monday", "not a day of the week"),
        ("-1 0 * * *", "not a minute"),
        ("5/10 0 * * *", "a step"),
        ("*/0 0 * * *", "a step"),
        ("*/x 0 * * *", "a step"),
        ("30-10 0 * * *", "backwards"),
        ("1, 0 * * *", "not a minute"),
        ("0 0 13 * fri", "not both"),
        ("0 0 30 2 *", "never comes"),
        ("0 0 31 4,6 *", "never comes"),
    ]:
        assert.fails(lambda: make(at), message)
    assert.eq(mock.calls("cmd.query"), [])

def test_quoting(ctx):
    argv = ["/bin/echo", "a b", "it's", "100%", '"$HOME" \\', ""]
    world()
    make(argv = argv)
    assert.eq(lines(".service", "Exec"), [r'ExecStart="/bin/echo" "a b" "it' + r"""'s" "100%%" "\"$$HOME\" \\" "" """.strip()])
    world(systemd = False)
    make("* * * * *", argv)
    assert.eq(mock.calls("cmd.ensure")[-1].args["env"]["LINE"], r"""* * * * * '/bin/echo' 'a b' 'it'\''s' '100'\%'' '"$HOME" \' ''""")

def test_refuses(ctx):
    world()
    for given, message in [
        ({"argv": []}, "full path"),
        ({"argv": ["true"]}, "full path"),
        ({"argv": ["/bin/a b"]}, "full path"),
        ({"argv": ["/bin/echo", "a\nUser=root"]}, "control character"),
        ({"user": "a\nb"}, "not the name of a user"),
        ({"zone": "Europe/Rome\nx"}, "not a time zone"),
        ({"jitter": "soon"}, "jitter"),
        ({"backend": "at"}, "backend"),
    ]:
        assert.fails(lambda: make(**given), message)
    assert.fails(lambda: no_job(host("a"), "../x"), "name")
    assert.eq(mock.calls("cmd.query"), [])

def test_no_job(ctx):
    world(changed = True)
    assert.true(no_job(host("a"), "backup"))
    assert.eq(scripts(), [("jobs/scripts/timer.sh", ["absent", "backup"]), ("jobs/scripts/cron.sh", ["backup", ""])])
    world(systemd = False)
    assert.true(not no_job(host("a"), "backup"))
    assert.eq(mock.calls("cmd.ensure")[-1].args["args"], ["backup", ""])
