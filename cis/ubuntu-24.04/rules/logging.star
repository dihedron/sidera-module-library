"""Section 6, logs and audit: journald, rsyslog, auditd and AIDE.

harden() of install.star calls logging(), and integrity() after all the other sections.
"""

load("@op//cmd", "cmd")
load("@op//file", "file")
load("@op//pkg", "pkg")
load("@op//service", "service")
load("//cis/ubuntu-24.04/rules/common.star", "conf", "directory", "put", "settings")

TOOLS = tools(
    required = ["find", "findmnt", "grep", "sort"],
    provides = provides(packages = ["rsyslog", "aide", "aide-common", "auditd", "audispd-plugins"], tools = ["aideinit", "auditctl", "augenrules"]),
)

# What auditd does when space runs out, and with full files.
AUDITD = {
    "max_log_file": 8,
    "max_log_file_action": "keep_logs",
    "space_left_action": "email",
    "action_mail_acct": "root",
    # CIS wants a host to stop rather than go on without an audit trail
    "admin_space_left_action": "halt",
    "disk_full_action": "halt",
    "disk_error_action": "halt",
}

# The programs that AIDE checks with all it has.
AUDIT_TOOLS = ["auditctl", "auditd", "ausearch", "aureport", "autrace", "augenrules"]

def logs(h):
    """Keeps the logs on disk with journald, which passes them to rsyslog (6.1).

    Args:
      h (host): the host, as root.

    Example:
      logs(h)
    """
    directory(h, "/etc/systemd/journald.conf.d")
    changed = put(h, "/etc/systemd/journald.conf.d/cis.conf", conf("journal", [
        "[Journal]",
        "Storage=persistent",
        "Compress=yes",
        "ForwardToSyslog=yes",
    ]))
    if changed:
        service.restart(h, name = "systemd-journald")
    changed = file.line(
        h,
        path = "/etc/rsyslog.conf",
        line = "$FileCreateMode 0640",
        match = "^\\$FileCreateMode\\s",
    ).changed
    service.service(h, name = "rsyslog", state = "started", enabled = True)
    if changed:
        service.restart(h, name = "rsyslog")

    # sysstat has a mask of its own for the files it writes every day
    if file.stat(h, path = "/etc/sysstat/sysstat").out.exists:
        file.line(h, path = "/etc/sysstat/sysstat", line = "UMASK=0027", match = "^UMASK=")

def audit(h):
    """Records what CIS wants on record, with auditd (6.2, level 2).

    The rules lock themselves until the next start of the host, so a change waits for
    that. The host stops when the disk of the records is full.

    Args:
      h (host): the host, as root, with the packages that logging() installs.

    Returns:
      list[string]: the reasons to restart the host; empty when nothing changed.

    Fails:
      When auditd does not start.

    Example:
      reasons = audit(h)
    """
    changed = False
    for line, key in [("%s = %s" % (k, v), k) for k, v in AUDITD.items()]:
        changed = file.line(h, path = "/etc/audit/auditd.conf", line = line, match = "^%s\\s*=" % key).changed or changed

    # every program that runs as somebody else
    found = cmd.query(
        h,
        src = "cis/scripts/logging_setuid.sh",
        _timeout = "20m",
        _name = "find setuid programs",
    ).out.stdout.splitlines()
    # Four files of rules, read in the order of their names; the last one locks them.
    rules = file.copy(h, src = "cis/ubuntu-24.04/files/audit.rules", dest = "/etc/audit/rules.d/50-cis.rules", mode = "0600").changed
    rules = put(h, "/etc/audit/rules.d/60-cis-privileged.rules", conf("setuid programs", [
        "-a always,exit -F path=%s -F perm=x -F auid>=1000 -F auid!=unset -k privileged" % path
        for path in found
    ]), mode = "0600") or rules
    rules = put(h, "/etc/audit/rules.d/99-finalize.rules", conf("no change until the next start", ["-e 2"]), mode = "0600") or rules
    # a simulation does not know what the package will bring
    paths = file.find(h, root = "/etc/audit/rules.d", glob = "*.rules").out.paths
    for path in paths if is_known(paths) else []:
        file.attrs(h, path = path, mode = "0600")
    service.service(h, name = "auditd", state = "started", enabled = True)
    if changed:
        # systemd may not restart it: the unit refuses
        cmd.run(h, argv = ["auditctl", "--signal", "reload"])
    # Put together now, and loaded at the next start of the host.
    if not rules:
        return []
    cmd.run(h, argv = ["augenrules"])
    return ["audit rules"]

def integrity(h, level):
    """Has AIDE know every file, and compare them every day (6.3).

    Call it last: its database holds the files as they are then. The first time takes
    minutes. A later change of files is reported until somebody makes a new database.

    Args:
      h (host): the host, as root, with the packages that logging() installs.
      level (int): the CIS level, 1 or 2; 2 checks the tools of the audit too.

    Fails:
      When AIDE cannot make its database within an hour.

    Example:
      integrity(h, 1)
    """
    if level > 1:
        file.block(
            h,
            path = "/etc/aide/aide.conf",
            block = "\n".join(["/usr/sbin/%s p+i+n+u+g+s+b+acl+xattrs+sha512" % t for t in AUDIT_TOOLS]),
        )

    cmd.ensure(
        h,
        check = """[ -z "$(find /var/log -type f -perm /u+x,g+wx,o+rwx ! -name '[bw]tmp*' ! -name 'lastlog*' -print -quit)" ]""",
        script = """find /var/log -type f ! -name '[bw]tmp*' ! -name 'lastlog*' | while IFS= read -r f; do chmod u-x,g-wx,o-rwx "$f"; done""",
        _name = "modes of the logs",
    )

    # last: it records the files as they are now
    cmd.ensure(
        h,
        check = "test -s /var/lib/aide/aide.db",
        script = "aideinit -y -f; chmod -R g-wx,o-rwx /var/log/aide",
        _timeout = "1h",
        _name = "AIDE database",
    )
    service.service(h, name = "dailyaidecheck.timer", state = "started", enabled = True)

def logging(h, p):
    """Applies the section, except for integrity(), which comes last of all.

    Args:
      h (host): the host, as root.
      p (struct): the parameters of the course: level.

    Returns:
      list[string]: the reasons to restart the host; empty when there are none.

    Fails:
      As audit().

    Example:
      reasons = logging(h.as_user("root"), ctx.params)
    """
    # all packages first: the rules of the audit name their setuid programs
    pkg.package(h, names = ["rsyslog", "aide", "aide-common"] + (["auditd", "audispd-plugins"] if p.level > 1 else []))
    logs(h)
    return audit(h) if p.level > 1 else []
