"""Section 1, initial setup: file systems, packages, SELinux, boot loader, cryptography, banners.

setup() runs them all; harden() of install.star calls it. The file systems of 1.1.2, on a
disk of their own, are in storage.star.
"""

load("@op//cmd", "cmd")
load("@op//file", "file")
load("@op//pkg", "pkg")
load("@op//service", "service")
load("//cis/rocky-10/rules/common.star", "conf", "directory", "put", "settings")

TOOLS = tools(
    required = ["findmnt", "getenforce", "grep", "grubby", "mktemp", "modprobe", "mount", "setenforce", "tr", "update-crypto-policies"],
    provides = provides(packages = ["libselinux", "selinux-policy-targeted", "sequoia-sq"]),
)

# 1.1.1: kernel modules of file systems and devices that a server does not need.
MODULES = ["cramfs", "freevxfs", "hfs", "hfsplus", "jffs2", "usb-storage", "firewire-core"]
# What level 2 adds.
MODULES_L2 = ["squashfs", "udf"]

# What a person sees at the login: nothing about the system.
BANNER = "Authorized users only. All activity may be monitored and reported.\n"

# The unit that mounts /tmp in memory, where no program can be started.
TMP_MOUNT = """# CIS Rocky Linux 10: /tmp on its own file system. Managed by sidera.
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

def packages(h, level):
    """Installs the tool that reads the keys of packages; level 2 installs no weak dependencies (1.2.1).

    At level 2 a package brings only what it requires, and not what it recommends.

    Args:
      h (host): the host, as root.
      level (int): the CIS level, 1 or 2.

    Example:
      packages(h, 1)
    """
    pkg.package(h, name = "sequoia-sq")
    if level > 1:
        file.line(h, path = "/etc/dnf/dnf.conf", line = "install_weak_deps=0", match = "^install_weak_deps\\s*=", after = "^\\[main\\]")

def selinux(h, level):
    """Keeps SELinux on, with the targeted policy; level 2 has it enforce (1.3).

    Args:
      h (host): the host, as root, where SELinux is not disabled.
      level (int): the CIS level, 1 or 2.

    Example:
      selinux(h, 2)
    """
    pkg.package(h, names = ["libselinux", "selinux-policy-targeted"])
    pkg.package(h, names = ["mcstrans", "setroubleshoot"], state = "absent")
    if level == 1:
        return
    file.line(h, path = "/etc/selinux/config", line = "SELINUX=enforcing", match = "^SELINUX=")
    cmd.ensure(
        h,
        check = '[ "$(getenforce)" = Enforcing ]',
        script = "setenforce 1",
        _name = "enforce SELinux",
    )

def bootloader(h, p):
    """Protects the settings of GRUB, and has the kernel audit from its start (1.4, 6.3.1).

    The password protects the editing of boot entries and the console of GRUB, not a plain
    start.

    Args:
      h (host): the host, as root.
      p (struct): the parameters of the course: level and grub_password_hash; an empty hash
        sets no password.

    Returns:
      list[string]: the reasons to restart the host; empty when there are none.

    Example:
      reasons = bootloader(h, p)
    """
    if p.grub_password_hash:
        # it protects editing and the console, not a plain start
        put(h, "/boot/grub2/user.cfg", "GRUB2_PASSWORD=%s\n" % p.grub_password_hash, mode = "0600")
    for path in file.find(h, root = "/boot/grub2").out.paths:
        file.attrs(h, path = path, mode = "0600", owner = "root", group = "root")
    if p.level == 1:
        return []
    changed = cmd.ensure(
        h,
        src = "cis/scripts/setup_bootloader.sh",
        args = ["audit=1", "audit_backlog_limit=8192"],
        _name = "kernel command line",
    ).changed
    return ["kernel command line"] if changed else []

# 1.6: modules of the system-wide policy of cryptography, which sshd follows.
CRYPTO = {
    "NO-SSHCBC": "cipher@SSH = -*-CBC",
    "NO-SSHWEAKCIPHERS": "cipher@SSH = -3DES-CBC -AES-128-CBC -AES-192-CBC -AES-256-CBC",
    "NO-SSHWEAKMACS": "mac@SSH = -HMAC-MD5* -UMAC-64* -UMAC-128* -HMAC-SHA1*",
    "NO-WEAKMAC": "mac = -*-128*",
}

def crypto(h):
    """Takes weak algorithms out of the system-wide policy of cryptography (1.6).

    The post-quantum key exchanges of the policy stay, and come first.

    A client that knows only those cannot connect any more. sshd restarts, and connections
    that are open go on.

    Args:
      h (host): the host, as root.

    Example:
      crypto(h)
    """
    changed = False
    for name, rule in CRYPTO.items():
        changed = put(h, "/etc/crypto-policies/policies/modules/%s.pmod" % name, conf("cryptography", [rule])) or changed
    want = ":".join(["DEFAULT"] + CRYPTO.keys())
    if cmd.ensure(
        h,
        check = '[ "$(update-crypto-policies --show)" = "$1" ]',
        script = 'update-crypto-policies --set "$1"',
        args = [want],
        _name = "policy of cryptography",
    ).changed:
        service.restart(h, name = "sshd")
    elif changed:
        cmd.run(h, argv = ["update-crypto-policies"])
        service.restart(h, name = "sshd")

def processes(h):
    """Keeps the memory of processes to themselves: no core dumps (1.5).

    The kernel parameters of 1.5 are in network.star.

    Args:
      h (host): the host, as root.

    Example:
      processes(h)
    """
    put(h, "/etc/security/limits.d/cis.conf", conf("no core dumps", ["* hard core 0"]))
    directory(h, "/etc/systemd/coredump.conf.d")
    put(h, "/etc/systemd/coredump.conf.d/cis.conf", conf("no core dumps", ["[Coredump]", "Storage=none", "ProcessSizeMax=0"]))

def banners(h):
    """Shows no name or version of the system, before the login or after it (1.7).

    Args:
      h (host): the host, as root.

    Example:
      banners(h)
    """
    for path in ["/etc/issue", "/etc/issue.net", "/etc/motd"]:
        put(h, path, BANNER)

def setup(h, p, mounted):
    """Applies the section, except for the file systems of storage.star.

    Args:
      h (host): the host, as root.
      p (struct): the parameters of the course: level, containers and
        grub_password_hash.
      mounted (list[string]): the mount points of the host.

    Returns:
      list[string]: the reasons to restart the host; empty when there are none.

    Example:
      reasons = setup(h.as_user("root"), ctx.params, mounted)
    """
    reasons = filesystems(h, p, mounted)
    packages(h, p.level)
    selinux(h, p.level)
    reasons += bootloader(h, p)
    crypto(h)
    processes(h)
    banners(h)
    return reasons
