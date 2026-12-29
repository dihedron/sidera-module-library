"""Section 7, maintenance: the modes of system files, and what a person must judge."""

load("@op//cmd", "cmd")
load("@op//file", "file")

TOOLS = tools(
    required = ["aa-status", "find", "findmnt", "grep", "sort", "uniq", "wc"],
    optional = ["ps"],
)

# The mode and the group of each file; its owner is root.
FILES = {
    "/etc/passwd": ("0644", "root"),
    "/etc/passwd-": ("0644", "root"),
    "/etc/group": ("0644", "root"),
    "/etc/group-": ("0644", "root"),
    "/etc/shadow": ("0640", "shadow"),
    "/etc/shadow-": ("0640", "shadow"),
    "/etc/gshadow": ("0640", "shadow"),
    "/etc/gshadow-": ("0640", "shadow"),
    "/etc/shells": ("0644", "root"),
    "/etc/security/opasswd": ("0600", "root"),
}

# What should have a file system of its own (1.1.2).
PARTITIONS = ["/home", "/var", "/var/tmp", "/var/log", "/var/log/audit"]

def maintenance(h):
    """Sets the modes of system files, and of the dot files and directories of the users.

    Args:
      h (host): the host, as root.

    Example:
      maintenance(h.as_user("root"))
    """
    for path, (mode, group) in FILES.items():
        if file.stat(h, path = path).out.exists:
            file.attrs(h, path = path, mode = mode, owner = "root", group = group)

    # 7.2.10: nobody else writes or reads the dot files of a user
    cmd.ensure(
        h,
        src = "cis/scripts/maintenance_dotfiles.sh",
        _name = "modes of the dot files",
    )
    cmd.ensure(
        h,
        src = "cis/ubuntu-26.04/rules/maintenance_dotdirs.sh",
        _name = "modes of the dot directories",
    )

def findings(h, p, mounted):
    """Looks for what the course does not decide, and changes nothing.

    That is: files that everybody can write or nobody owns, accounts with the same ID or
    without a password, sudo without a password, and the options of the course that were
    not used.

    Args:
      h (host): the host, as root.
      p (struct): the parameters of the course: apt_https and grub_password_hash.
      mounted (list[string]): the mount points of the host.

    Returns:
      list[string]: a line for each finding, for a person to read.

    Fails:
      When the search takes more than 20 minutes.

    Example:
      for line in findings(h, p, mounted):
          log.warn(line, host = h.name)
    """
    left = ["no file system of its own (1.1.2): " + m for m in PARTITIONS if m not in mounted]
    if not p.grub_password_hash:
        left.append("no boot loader password (1.4.1): set grub_password_hash")
    if not p.apt_https:
        left.append("package sources without HTTPS (1.2.1.10, 1.2.1.11), if there are any: apt_https is false")
    return left + cmd.query(h, src = "cis/scripts/maintenance_findings.sh", _timeout = "20m", _name = "look for what people must judge").out.stdout.splitlines()
