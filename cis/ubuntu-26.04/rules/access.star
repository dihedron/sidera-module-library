"""Section 5, access: SSH, sudo, PAM, and the accounts.

access() runs them all; harden() of install.star calls it.
"""

load("@op//cmd", "cmd")
load("@op//file", "file")
load("@op//pkg", "pkg")
load("@op//service", "service")
load("@op//user", "user")
load("//cis/ubuntu-26.04/rules/common.star", "conf", "put", "settings")

TOOLS = tools(
    required = ["chage", "grep", "sshd", "systemctl", "systemd-run", "tar", "visudo"],
    provides = provides(packages = ["libpam-runtime", "libpam-modules", "libpam-pwquality", "cracklib-runtime"], tools = ["pam-auth-update"]),
)

# What sshd is told at both levels, its algorithms included.
SSHD = {
    "Banner": "/etc/issue.net",
    "Ciphers": "aes256-gcm@openssh.com,aes128-gcm@openssh.com,aes256-ctr,aes192-ctr,aes128-ctr",
    "ClientAliveInterval": 300,
    "ClientAliveCountMax": 3,
    "DisableForwarding": "yes",
    "GSSAPIAuthentication": "no",
    "HostbasedAuthentication": "no",
    "IgnoreRhosts": "yes",
    # what OpenSSH offers by itself, post-quantum algorithms first, without those of SHA-1
    "KexAlgorithms": "-diffie-hellman-group1-sha1,diffie-hellman-group14-sha1,diffie-hellman-group-exchange-sha1",
    "LoginGraceTime": 60,
    "LogLevel": "INFO",
    "MACs": "hmac-sha2-512-etm@openssh.com,hmac-sha2-256-etm@openssh.com,hmac-sha2-512,hmac-sha2-256",
    "MaxAuthTries": 4,
    "MaxSessions": 10,
    "MaxStartups": "10:30:60",
    "PermitEmptyPasswords": "no",
    "PermitRootLogin": "no",
    "PermitUserEnvironment": "no",
    "UsePAM": "yes",
}

# 5.3.2: profiles of pam-auth-update, which keeps them when packages change.
PAM = {
    "cis-faillock": """Name: CIS: lock an account after failed logins
Default: yes
Priority: 1025
Auth-Type: Primary
Auth:
	requisite	pam_faillock.so preauth
Account-Type: Primary
Account:
	required	pam_faillock.so
""",
    "cis-faillock-fail": """Name: CIS: count failed logins
Default: yes
Priority: 0
Auth-Type: Primary
Auth:
	[default=die]	pam_faillock.so authfail
""",
    "cis-pwhistory": """Name: CIS: no password used before
Default: yes
Priority: 1023
Password-Type: Primary
Password:
	requisite	pam_pwhistory.so remember=24 enforce_for_root use_authtok try_first_pass
""",
}

# The group whose members may use su. Nobody is in it.
SU_GROUP = "sugroup"

def sshd(h, p):
    """Restricts the server of SSH, and who may log in (5.1).

    The settings are checked before sshd reads them, and connections that are open go on.

    Args:
      h (host): the host, as root; h.user is let in, whoever else is not.
      p (struct): the parameters of the course: ssh_users.

    Fails:
      When sshd refuses the settings. It goes on with the old ones then, until it restarts.

    Example:
      sshd(h, p)
    """
    values = dict(SSHD)

    # the user of this connection is always let in
    values["AllowUsers"] = " ".join(sorted({u: True for u in [h.user] + p.ssh_users}.keys()))
    file.attrs(h, path = "/etc/ssh/sshd_config.d", mode = "0700", owner = "root", group = "root")
    changed = put(h, "/etc/ssh/sshd_config.d/00-cis.conf", conf("SSH server", settings(values)), mode = "0600")
    for path in ["/etc/ssh/sshd_config"] + file.find(h, root = "/etc/ssh/sshd_config.d", glob = "*.conf").out.paths:
        file.attrs(h, path = path, mode = "0600", owner = "root", group = "root")
    if changed:
        cmd.query(h, script = "sshd -t", _name = "check the configuration of sshd")
        service.reload(h, name = "ssh")

def sudo(h):
    """Has sudo use a terminal of its own and ask again after 15 minutes; closes su (5.2).

    Its log is the journal, which logging.star keeps on disk: the sudo of Ubuntu 26.04,
    sudo-rs, knows no log file of its own and refuses the setting.

    Args:
      h (host): the host, as root.

    Fails:
      When visudo refuses the rules, which are not written then.

    Example:
      sudo(h)
    """
    put(h, "/etc/sudoers.d/cis", conf("sudo", [
        "Defaults use_pty",
        "Defaults timestamp_timeout=15",
    ]), mode = "0440", validate = ["visudo", "-cqf", "{}"])

    # nobody is in this group, so nobody can use su
    user.group(h, name = SU_GROUP)
    file.line(
        h,
        path = "/etc/pam.d/su",
        line = "auth required pam_wheel.so use_uid group=" + SU_GROUP,
        match = "^auth\\s+required\\s+pam_wheel\\.so",
        after = "pam_rootok\\.so",
    )

def sudo_password(h, ref):
    """Has sudo ask for a password: takes NOPASSWD out of its rules (5.2.4).

    If the password that the fleet gives to sudo is wrong, nobody could undo this. So the
    old rules come back by themselves after two minutes, unless an operation that needs
    sudo succeeds first.

    Args:
      h (host): the host, as root; h.user gets the password.
      ref (string): the reference to the hash of the password, such as "env:HASH". The
        fleet must have the password itself as become_password.

    Fails:
      When sudo does not accept the password.

    Example:
      sudo_password(h, "env:SUDO_HASH")
    """
    user.user(h, name = h.user, password_hash = secret(ref))
    if cmd.ensure(
        h,
        src = "cis/scripts/access_sudo_password.sh",
        _name = "sudo with a password",
    ).changed:
        # it runs only if sudo took the password
        cmd.sh(h, script = "systemctl stop cis-sudo-undo.timer; rm -f /root/cis-sudoers.tar", _name = "keep the new rules")

def pam(h, level):
    """Asks for good passwords, and locks an account after four failed logins (5.3).

    A password has 14 characters or more, of four classes, and is none of the last 24. A
    locked account opens again after 15 minutes; at level 2 root is locked too, for one.

    Args:
      h (host): the host, as root.
      level (int): the CIS level, 1 or 2.

    Example:
      pam(h, 1)
    """
    pkg.package(h, names = ["libpam-runtime", "libpam-modules", "libpam-pwquality", "cracklib-runtime"])
    put(h, "/etc/security/pwquality.conf", conf("quality of passwords", [
        "minlen = 14",
        "minclass = 4",
        "dcredit = -1",
        "lcredit = -1",
        "ocredit = -1",
        "ucredit = -1",
        "difok = 2",
        "maxrepeat = 3",
        "maxsequence = 3",
        "dictcheck = 1",
        "enforcing = 1",
        "enforce_for_root",
    ]))
    put(h, "/etc/security/faillock.conf", conf("locking of accounts", ["deny = 4", "unlock_time = 900"] + (
        ["even_deny_root", "root_unlock_time = 60"] if level > 1 else []
    )))
    for name, text in PAM.items():
        put(h, "/usr/share/pam-configs/" + name, text)
    file.replace(h, path = "/usr/share/pam-configs/unix", regex = "(pam_unix\\.so.*) nullok", repl = "$1")
    cmd.ensure(
        h,
        src = "cis/scripts/access_pam.sh",
        args = PAM.keys() + ["pwquality", "unix"],
        _name = "pam-auth-update",
    )

def accounts(h, level):
    """Limits the age of passwords, idle shells and the mode of new files (5.4).

    A password lasts a year, and an account is off 45 days after it expired. A shell ends
    after 15 minutes without input. This changes the accounts that there are, too.

    Args:
      h (host): the host, as root.
      level (int): the CIS level, 1 or 2; 2 wants a password to last a day at least.

    Example:
      accounts(h, 1)
    """
    ages = {"PASS_MAX_DAYS": 365, "PASS_WARN_AGE": 7, "ENCRYPT_METHOD": "YESCRYPT", "UMASK": "027"}
    if level > 1:
        ages["PASS_MIN_DAYS"] = 1
    for k, v in ages.items():
        file.line(h, path = "/etc/login.defs", line = "%s\t%s" % (k, v), match = "^#?\\s*%s\\s" % k)
    file.line(h, path = "/etc/default/useradd", line = "INACTIVE=45", match = "^#?\\s*INACTIVE=")

    # login.defs is for new users only; an account without a password has no age
    cmd.ensure(
        h,
        src = "cis/scripts/access_ages.sh",
        args = [str(1 if level > 1 else 0)],
        _name = "ages of the passwords there are",
    )
    put(h, "/etc/profile.d/cis.sh", conf("shells", ["umask 027", "TMOUT=900", "readonly TMOUT", "export TMOUT"]))
    file.line(h, path = "/etc/bash.bashrc", line = "umask 027", match = "^umask\\s")

    # who may only not log in has no shell
    file.replace(h, path = "/etc/shells", regex = "^([^#\\n]*/nologin)$", repl = "# cis: $1")

def access(h, p):
    """Applies the whole section.

    Args:
      h (host): the host, as root.
      p (struct): the parameters of the course: level, ssh_users and sudo_password_hash.

    Fails:
      As sshd(), sudo() and sudo_password().

    Example:
      access(h.as_user("root"), ctx.params)
    """
    sshd(h, p)
    sudo(h)
    pam(h, p.level)
    if p.sudo_password_hash:
        sudo_password(h, p.sudo_password_hash)
    accounts(h, p.level)
