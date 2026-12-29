"""Section 6, logs and audit: journald, auditd and AIDE.

harden() of install.star calls logging(), and integrity() after all the other sections.
"""

load("@op//cmd", "cmd")
load("@op//file", "file")
load("@op//pkg", "pkg")
load("@op//service", "service")
load("//cis/rocky-10/rules/common.star", "conf", "directory", "put", "settings")

TOOLS = tools(
    required = ["find", "findmnt", "grep", "sort"],
    provides = provides(packages = ["aide", "systemd-journal-remote", "audit", "audispd-plugins"], tools = ["aide", "auditctl", "augenrules"]),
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

# 6.3.3: changes of these files are recorded, by the key of the rule. A path with "/" at
# the end means all that is below it.
WATCHED = {
    "actions": ["/etc/sudoers", "/etc/sudoers.d/"],
    "maintenance": ["/var/log/sudo.log"],
    "time-change": ["/etc/localtime"],
    "system-locale": [
        "/etc/issue",
        "/etc/issue.net",
        "/etc/hosts",
        "/etc/hostname",
        "/etc/sysconfig/network",
        # the checks of ComplianceAsCode want the first and the last by themselves
        "/etc/NetworkManager",
        "/etc/NetworkManager/",
        "/etc/NetworkManager/system-connections/",
    ],
    "identity": [
        "/etc/group",
        "/etc/passwd",
        "/etc/gshadow",
        "/etc/shadow",
        "/etc/security/opasswd",
        "/etc/nsswitch.conf",
        "/etc/pam.conf",
        "/etc/pam.d/",
    ],
    "session": ["/var/run/utmp", "/var/log/wtmp", "/var/log/btmp"],
    "logins": ["/var/log/lastlog", "/var/run/faillock"],
    "MAC-policy": ["/etc/selinux/", "/usr/share/selinux/"],
}

def watches():
    """Makes the audit rules for the files of WATCHED.

    Returns:
      list[string]: the rules, for conf().

    Example:
      put(h, "/etc/audit/rules.d/55-cis-watched.rules", conf("files watched", watches()))
    """
    lines = []
    for key, paths in WATCHED.items():
        for path in paths:
            what = "dir" if path.endswith("/") else "path"
            for arch in ["b32", "b64"]:
                lines.append("-a always,exit -F arch=%s -F %s=%s -F perm=wa -F key=%s" % (arch, what, path, key))
    return lines

# The programs that AIDE checks with all it has.
AUDIT_TOOLS = ["auditctl", "auditd", "ausearch", "aureport", "autrace", "augenrules"]

def logs(h, url):
    """Keeps the logs on disk, with journald only (6.2).

    CIS wants one logger, so rsyslog, which Rocky Linux enables next to it, goes off. It also
    wants the journal to go to another host, for which it needs that host.

    Args:
      h (host): the host, as root.
      url (string): the systemd-journal-remote that takes the journal, or an empty string.
        With HTTPS the host needs a certificate, where journal-upload.conf(5) says.

    Fails:
      When the service that sends the journal does not start.

    Example:
      logs(h, "https://logs.example.com:19532")
    """
    directory(h, "/etc/systemd/journald.conf.d")
    changed = put(h, "/etc/systemd/journald.conf.d/cis.conf", conf("journal", [
        "[Journal]",
        "Storage=persistent",
        "Compress=yes",
        "ForwardToSyslog=no",
    ]))
    if changed:
        service.restart(h, name = "systemd-journald")
    # It would take in the logs of other hosts.
    service.service(h, name = "systemd-journal-remote.socket", state = "stopped", masked = True)  # no logs of others
    if url:
        directory(h, "/etc/systemd/journal-upload.conf.d")
        changed = put(h, "/etc/systemd/journal-upload.conf.d/cis.conf", conf("where the journal goes", ["[Upload]", "URL=" + url]))
        service.service(h, name = "systemd-journal-upload", state = "started", enabled = True)
        if changed:
            service.restart(h, name = "systemd-journal-upload")
    if file.stat(h, path = "/etc/rsyslog.conf").out.exists:
        # for who turns it on again
        put(h, "/etc/rsyslog.d/00-cis.conf", conf("modes of the logs", ["$FileCreateMode 0640"]))
        service.service(h, name = "rsyslog", state = "stopped", enabled = False)

def audit(h):
    """Records what CIS wants on record, with auditd (6.3, level 2).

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
    rules = file.copy(h, src = "cis/rocky-10/files/audit.rules", dest = "/etc/audit/rules.d/50-cis.rules", mode = "0600").changed
    rules = put(h, "/etc/audit/rules.d/55-cis-watched.rules", conf("files watched", watches()), mode = "0600") or rules
    rules = put(h, "/etc/audit/rules.d/60-cis-privileged.rules", conf("setuid programs", [
        "-a always,exit -F arch=%s -F path=%s -F perm=x -F auid>=1000 -F auid!=unset -k privileged" % (arch, path)
        for path in found
        for arch in ["b64", "b32"]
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

def integrity(h):
    """Has AIDE know every file, and compare them every night (6.1).

    Call it last: its database holds the files as they are then. The first time takes
    minutes. A later change of files is reported until somebody makes a new database.

    Args:
      h (host): the host, as root, with the packages that logging() installs.

    Fails:
      When AIDE cannot make its database within an hour.

    Example:
      integrity(h)
    """
    file.block(
        h,
        path = "/etc/aide.conf",
        block = "\n".join(["/usr/sbin/%s p+i+n+u+g+s+b+acl+selinux+xattrs+sha512" % t for t in AUDIT_TOOLS]),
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
        check = "test -s /var/lib/aide/aide.db.gz",
        script = "aide --init >/dev/null && mv -f /var/lib/aide/aide.db.new.gz /var/lib/aide/aide.db.gz",
        _timeout = "1h",
        _name = "AIDE database",
    )
    put(h, "/etc/cron.d/cis-aide", conf("check of the files", ["05 4 * * * root /usr/sbin/aide --check"]), mode = "0600")

def logging(h, p):
    """Applies the section, except for integrity(), which comes last of all.

    Args:
      h (host): the host, as root.
      p (struct): the parameters of the course: level and journal_url.

    Returns:
      list[string]: the reasons to restart the host; empty when there are none.

    Fails:
      As logs() and audit().

    Example:
      reasons = logging(h.as_user("root"), ctx.params)
    """
    # all packages first: the rules of the audit name their setuid programs
    pkg.package(h, names = ["aide", "systemd-journal-remote"] + (["audit", "audispd-plugins"] if p.level > 1 else []))
    logs(h, p.journal_url)
    return audit(h) if p.level > 1 else []
