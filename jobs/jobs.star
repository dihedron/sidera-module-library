"""Commands that a host runs at set times.

With systemd a job is a timer, and elsewhere a line in a crontab. The host runs it by
itself, also when no server reaches it. To apply a course at set times, use a schedule
of sidera serve instead.

  job(h, "backup", ["/usr/local/bin/backup", "--all"], at = "30 2 * * *", user = "backup")
  no_job(h, "old-backup")
"""

load("@op//cmd", "cmd")
load("@op//file", "file")

REQUIRES = requires(sidera = "[0.18.0,)")

TOOLS = tools(
    # of systemd on some hosts, of cron on others; pgrep on the BSDs
    optional = ["crontab", "grep", "pgrep", "systemctl", "systemd-analyze"],
)

_MONTHS = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
_DAYS = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]

# The fields of the times: the name, the first and the last value, and the names that
# the values may have.
_FIELDS = [
    ("minute", 0, 59, {}),
    ("hour", 0, 23, {}),
    ("day of the month", 1, 31, {}),
    ("month", 1, 12, {m: i + 1 for i, m in enumerate(_MONTHS)}),
    ("day of the week", 0, 6, {d: i for i, d in enumerate(_DAYS)}),
]

def _values(text, field):
    """The values of one field of the times, in order; None if it is all of them."""
    what, first, last, names = field

    def number(t):
        n = names.get(t.lower())
        if n == None:
            if not re.match(r"\d{1,2}$", t):
                fail("at: %r is not a %s" % (text, what))
            n = int(t)
        if n < first or n > last:
            fail("at: %r is not a %s, which goes from %d to %d" % (text, what, first, last))
        return n

    out = {}
    for part in text.split(","):
        span, slash, step = part.partition("/")
        low, dash, high = span.partition("-")
        if span == "*":
            low, high = first, last
        else:
            low, high = number(low), number(high if dash else low)
        if low > high:
            fail("at: %r goes backwards" % part)
        if slash and (not re.match(r"[1-9]\d?$", step) or span != "*" and not dash):
            fail("at: %r: a step has the form */5 or 10-40/5" % part)
        for v in range(low, high + 1, int(step) if slash else 1):
            out[v] = True
    return None if len(out) == last - first + 1 else sorted(out.keys())

def _times(at):
    """The five fields of cron, read and checked."""
    fields = at.split()
    if len(fields) != 5:
        fail("at: %r: it must be the five fields of cron, minute, hour, day of the month, month and day of the week, such as \"30 2 * * *\"" % at)
    t = [_values(text, field) for text, field in zip(fields, _FIELDS)]
    days, months, week = t[2:]
    if days and week:
        fail("at: %r: give a day of the month or a day of the week, and not both: cron would take either, and systemd only a day that is both" % at)
    if days and months and not [m for m in months if days[0] <= (29 if m == 2 else 30 if m in (4, 6, 9, 11) else 31)]:
        fail("at: %r never comes" % at)
    return t

def _calendar(t, zone):
    """The times in the words of systemd."""
    minutes, hours, days, months, week = t

    def field(values):
        return "*" if values == None else ",".join([("0" if v < 10 else "") + str(v) for v in values])

    return "%s*-%s-%s %s:%s:00%s" % (
        "" if week == None else ",".join([_DAYS[d].title() for d in week]) + " ",
        field(months),
        field(days),
        field(hours),
        field(minutes),
        " " + zone if zone else "",
    )

def _cron(t, argv):
    """The line of a crontab: the times, and the command for the shell."""
    # cron makes a line break of a %, unless a \ is before it. Outside of the quotes the
    # shell takes that \ away where cron leaves it, as the one of BusyBox does.
    words = ["'" + a.replace("'", "'\\''").replace("%", "'\\%'") + "'" for a in argv]
    return " ".join(["*" if f == None else ",".join([str(v) for v in f]) for f in t] + words)

def _command(argv):
    """The command in the words of systemd, for which $ and % are special."""
    return " ".join(['"' + a.replace("\\", "\\\\").replace('"', '\\"').replace("$", "$$").replace("%", "%%") + '"' for a in argv])

def _check_name(name):
    """Refuses a name that cannot be in the name of a unit."""
    if not re.match(r"[A-Za-z0-9][A-Za-z0-9_-]{0,63}$", name):
        fail("name %r: it must be letters, digits, _ and -, at most 64" % name)

def job(h, name, argv, at, user = "root", zone = "", catch_up = False, jitter = "", backend = "auto"):
    """Makes sure that a host runs a command at set times.

    With systemd it writes the service and the timer sidera-job-NAME, and starts the
    timer; "systemctl list-timers" shows when the job runs next, and "journalctl -u
    sidera-job-NAME" what it said. A run that takes longer than the time to the next
    one delays it. Elsewhere the job is a line in the crontab of the user, cron sends
    what it said by mail, and runs may overlap.

    There is no shell: for a pipe or a redirection, put a script on the host and run
    that. Everybody on the host can read the command, so it is no place for a secret.

    Args:
      h (host): the host.
      name (string): the name of the job: letters, digits, _ and -.
      argv (list[string]): the command and its arguments. The command is a full path.
      at (string): when, in the five fields of cron: minute, hour, day of the month,
        month and day of the week, such as "*/15 8-18 * * mon-fri".
      user (string): the account that it runs as, which must exist.
      zone (string): the time zone of at, such as "Europe/Rome"; empty for that of the
        host. With systemd only.
      catch_up (bool): run the job at the start of the host if a time was missed while
        it was off. With systemd only.
      jitter (string): wait up to this long, by chance, each time, such as "10m", so
        that many hosts do not start at once. With systemd only.
      backend (string): "systemd" or "cron"; "auto" takes systemd where it runs.

    Returns:
      bool: whether something changed.

    Fails:
      When at is not a time, or never comes; when it has both a day of the month and
      one of the week; when the command is not a full path; or when zone, catch_up or
      jitter is given on a host with cron. With exit_code when the host does not know
      the zone. With precondition when no cron daemon runs, or there is no such user.

    Example:
      job(h, "backup", ["/usr/local/bin/backup", "--all"], at = "30 2 * * *", user = "backup")
      job(h, "report", ["/usr/local/bin/report"], at = "0 8 * * mon-fri", zone = "Europe/Rome", catch_up = True, jitter = "10m")
    """
    _check_name(name)
    t = _times(at)
    if not argv or not re.match(r"/[A-Za-z0-9_./+@-]*$", argv[0]):
        fail("%s: argv must begin with the full path of the command" % name)
    for a in argv:
        if re.search(r"\pC", a):
            fail("%s: the argument %r has a line break or another control character" % (name, a))
    if not re.match(r"[A-Za-z_][A-Za-z0-9_.-]{0,31}$", user):
        fail("%s: %r is not the name of a user" % (name, user))
    if zone and not re.match(r"[A-Za-z][A-Za-z0-9_+/-]{0,63}$", zone):
        fail("%s: %r is not a time zone, such as Europe/Rome" % (name, zone))
    if jitter and not re.match(r"([0-9]+[hms])+$", jitter):
        fail("%s: jitter %r is not a time such as 10m" % (name, jitter))
    if backend not in ["auto", "cron", "systemd"]:
        fail("%s: backend %r: it must be auto, cron or systemd" % (name, backend))

    systemd = cmd.query(h, script = "test -d /run/systemd/system", ok_codes = [0, 1]).out.exit_code == 0
    if backend == "systemd" and not systemd:
        fail("%s: %s does not run systemd" % (name, h.name))
    if backend == "cron" or not systemd:
        if zone or catch_up or jitter:
            fail("%s: %s: zone, catch_up and jitter need systemd, and this job goes to cron" % (name, h.name))
        # A job that moves here from systemd must not run twice.
        moved = systemd and _timer(h, "absent", name)
        return _crontab(h, name, user, _cron(t, argv)) or moved

    calendar = _calendar(t, zone)
    # systemd would take a zone that it does not know for a timer without times
    cmd.query(h, script = 'systemd-analyze calendar "$1" >/dev/null', args = [calendar])
    changed = [
        _crontab(h, name, "", ""),
        file.content(h, path = "/etc/systemd/system/sidera-job-%s.service" % name, mode = "0644", _become = True,
            data = template.render(src = "jobs/templates/job.service", name = name, user = user, command = _command(argv))).changed,
        file.content(h, path = "/etc/systemd/system/sidera-job-%s.timer" % name, mode = "0644", _become = True,
            data = template.render(src = "jobs/templates/job.timer", name = name, calendar = calendar, catch_up = catch_up, jitter = jitter)).changed,
        _timer(h, "present", name),
    ]
    return any(changed)

def _timer(h, state, name):
    """Starts the timer of a job, or removes it with its files."""
    return cmd.ensure(h, src = "jobs/scripts/timer.sh", args = [state, name], _become = True).changed

def _crontab(h, name, user, line):
    """Puts a job into the crontab of a user, and out of all others."""
    return cmd.ensure(h, src = "jobs/scripts/cron.sh", args = [name, user], env = {"LINE": line}, _become = True).changed

def no_job(h, name):
    """Makes sure that a host has no such job, with systemd or in any crontab.

    A run that is going on ends by itself.

    Args:
      h (host): the host.
      name (string): the name that job() got.

    Returns:
      bool: whether something changed.

    Fails:
      When the name cannot be one.

    Example:
      no_job(h, "backup")
    """
    _check_name(name)
    systemd = cmd.query(h, script = "test -d /run/systemd/system", ok_codes = [0, 1]).out.exit_code == 0
    timer = systemd and _timer(h, "absent", name)
    return _crontab(h, name, "", "") or timer
