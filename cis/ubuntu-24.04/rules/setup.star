"""Section 1, initial setup: file systems, AppArmor, boot loader, processes, banners.

setup() runs them all; harden() of install.star calls it. The file systems of 1.1.2, on a
disk of their own, are in storage.star.
"""

load("@op//cmd", "cmd")
load("@op//file", "file")
load("@op//pkg", "pkg")
load("@op//service", "service")
load("//cis/ubuntu-24.04/rules/common.star", "conf", "directory", "put", "settings")

TOOLS = tools(
    required = ["bash", "findmnt", "grep", "ln", "modprobe", "mount", "tr", "update-grub"],
    provides = provides(packages = ["apparmor", "apparmor-utils"], tools = ["aa-enforce", "aa-status", "apparmor_parser"]),
)

# 1.1.1: kernel modules of file systems and devices that a server does not need.
MODULES = ["cramfs", "freevxfs", "hfs", "hfsplus", "jffs2", "usb-storage"]
# What level 2 adds.
MODULES_L2 = ["udf", "firewire-core"]

# What a person sees before the login: nothing about the system.
BANNER = "Authorized users only. All activity may be monitored and reported.\n"

# The unit that mounts /tmp in memory, where no program can be started.
TMP_MOUNT = """# CIS Ubuntu 24.04: /tmp on its own file system. Managed by sidera.
[Unit]
Description=Temporary Directory /tmp
ConditionPathIsSymbolicLink=!/tmp
DefaultDependencies=no
Conflicts=umount.target
Before=local-fs.target umount.target
After=swap.target

[Mount]
What=tmpfs
Where=/tmp
Type=tmpfs
Options=mode=1777,strictatime,nosuid,nodev,noexec,size=50%,nr_inodes=1m

[Install]
WantedBy=local-fs.target
"""

def block_modules(h, title, names):
    """Keeps kernel modules out, and unloads those that nothing uses.

    One in use stays until the host restarts.

    Args:
      h (host): the host, as root.
      title (string): what they are, in one word: it names the file of the settings.
      names (list[string]): the modules.

    Example:
      block_modules(h, "protocols", ["dccp", "sctp"])
    """
    lines = []
    for m in names:
        lines += ["install %s /bin/false" % m, "blacklist %s" % m]
    put(h, "/etc/modprobe.d/cis-%s.conf" % title, conf(title, lines))
    cmd.ensure(
        h,
        src = "cis/scripts/setup_modules.sh",
        args = names,
        _name = "unload " + title + " modules",
    )

def filesystems(h, p, mounted):
    """Restricts /tmp and /dev/shm, and blocks modules (1.1).

    At level 2 without p.containers it blocks overlayfs too, which containers need.

    Args:
      h (host): the host, as root.
      p (struct): the parameters of the course: level and containers.
      mounted (list[string]): the mount points of the host.

    Returns:
      list[string]: the reasons to restart the host; empty when there are none.

    Example:
      reasons = filesystems(h, p, mounted)
    """
    modules = MODULES + (MODULES_L2 if p.level > 1 else [])
    if p.level > 1 and not p.containers:
        modules.append("overlay")
    block_modules(h, "filesystems", modules)

    file.line(
        h,
        path = "/etc/fstab",
        line = "tmpfs /dev/shm tmpfs defaults,nodev,nosuid,noexec 0 0",
        match = "^[^#]\\S*\\s+/dev/shm\\s",
    )
    cmd.ensure(
        h,
        check = 'findmnt -no OPTIONS /dev/shm | grep -qw noexec',
        script = "mount -o remount,nodev,nosuid,noexec /dev/shm",
        _name = "/dev/shm options",
    )

    # The administrator's own /tmp, of /etc/fstab, stays as it is: findings() says
    # when it lets programs start.
    if cmd.query(h, script = "findmnt --fstab -n /tmp || true").out.stdout:
        return []
    put(h, "/etc/systemd/system/tmp.mount", TMP_MOUNT)
    service.service(h, name = "tmp.mount", enabled = True, daemon_reload = True)
    if "/tmp" not in mounted:
        # A mount over a /tmp in use hides its files, so it waits for a restart.
        return ["/tmp on tmpfs"]
    cmd.ensure(
        h,
        check = 'findmnt -no OPTIONS /tmp | grep -qw noexec',
        script = "mount -o remount,nodev,nosuid,noexec /tmp",
        _name = "/tmp options",
    )
    return []

def apparmor(h, level):
    """Keeps AppArmor on; level 2 has every profile enforce (1.3).

    Ubuntu ships profiles marked unconfined, to allow user namespaces to single programs.
    Enforcing them breaks these, so this takes out those whose program is not there, and
    puts them back once it is.

    Args:
      h (host): the host, as root.
      level (int): the CIS level, 1 or 2.

    Example:
      apparmor(h, 2)
    """
    pkg.package(h, names = ["apparmor", "apparmor-utils"])
    for what in ["disable", "enable"]:
        cmd.ensure(
            h,
            src = "cis/scripts/setup_apparmor.sh",
            args = [what],
            _name = "apparmor: %s unconfined profiles" % what,
        )
    if level > 1:
        cmd.ensure(
            h,
            src = "cis/scripts/setup_apparmor_enforce.sh",
            _name = "apparmor: enforce",
        )

def bootloader(h, p):
    """Protects the settings of GRUB, and has the kernel use AppArmor, and audit at level 2.

    These are 1.3.1.2, 1.4 and 6.2.1.3 of the benchmark.

    The password protects the editing of boot entries and the console of GRUB, not a plain
    start.

    Args:
      h (host): the host, as root.
      p (struct): the parameters of the course: level and grub_password_hash; an empty hash
        sets no password.

    Returns:
      list[string]: the reasons to restart the host; empty when there are none.

    Fails:
      When update-grub fails.

    Example:
      reasons = bootloader(h, p)
    """
    args = "apparmor=1 security=apparmor"
    if p.level > 1:
        args += " audit=1 audit_backlog_limit=8192"
    changed = put(h, "/etc/default/grub.d/90-cis.cfg", conf("kernel command line", [
        'GRUB_CMDLINE_LINUX="$GRUB_CMDLINE_LINUX %s"' % args,
    ]))
    if p.grub_password_hash:
        changed = put(h, "/etc/grub.d/01_cis", """#!/bin/sh
cat <<'EOF'
set superusers="root"
password_pbkdf2 root %s
EOF
""" % p.grub_password_hash, mode = "0700") or changed

        # The password protects editing and the console, not a plain start.
        changed = file.replace(
            h,
            path = "/etc/grub.d/10_linux",
            regex = '^CLASS="--class gnu-linux --class gnu --class os"$',
            repl = 'CLASS="--class gnu-linux --class gnu --class os --unrestricted"',
        ).changed or changed
    if changed:
        cmd.run(h, argv = ["update-grub"])
    file.attrs(h, path = "/boot/grub/grub.cfg", mode = "0600", owner = "root", group = "root")
    return ["kernel command line"] if changed else []

def processes(h):
    """Keeps the memory of processes to themselves: no core dumps, no crash reports (1.5).

    The kernel parameters of 1.5 are in network.star.

    Args:
      h (host): the host, as root.

    Example:
      processes(h)
    """
    put(h, "/etc/security/limits.d/cis.conf", conf("no core dumps", ["* hard core 0"]))
    directory(h, "/etc/systemd/coredump.conf.d")
    put(h, "/etc/systemd/coredump.conf.d/cis.conf", conf("no core dumps", ["[Coredump]", "Storage=none", "ProcessSizeMax=0"]))
    pkg.package(h, names = ["prelink", "apport"], state = "absent")

def banners(h):
    """Shows no name or version of the system before the login (1.6).

    Args:
      h (host): the host, as root.

    Example:
      banners(h)
    """
    for path in ["/etc/issue", "/etc/issue.net"]:
        put(h, path, BANNER)

def setup(h, p, mounted):
    """Applies the section, except for the file systems of storage.star.

    Args:
      h (host): the host, as root.
      p (struct): the parameters of the course: level, containers and grub_password_hash.
      mounted (list[string]): the mount points of the host.

    Returns:
      list[string]: the reasons to restart the host; empty when there are none.

    Example:
      reasons = setup(h.as_user("root"), ctx.params, mounted)
    """
    reasons = filesystems(h, p, mounted)
    apparmor(h, p.level)
    reasons += bootloader(h, p)
    processes(h)
    banners(h)
    return reasons
