"""Section 1.1.2: file systems of their own for /home and /var, on an empty second disk."""

load("@op//cmd", "cmd")
load("@op//file", "file")
load("@op//pkg", "pkg")
load("@op//system", "system")

TOOLS = tools(
    required = ["blkid", "journalctl", "lsblk", "mkfs.ext4", "mktemp", "mount", "sync", "systemctl", "tr", "umount", "wipefs"],
    provides = provides(packages = ["lvm2", "tar"], tools = ["lvcreate", "pvcreate", "tar", "vgcreate", "vgs"]),
)

# By mount point: the volume, its share of the disk in percent, and the mount options.
VOLUMES = {
    "/home": ("home", 10, "nodev,nosuid"),
    "/var": ("var", 55, "nodev,nosuid"),
    "/var/tmp": ("var_tmp", 10, "nodev,nosuid,noexec"),
    "/var/log": ("log", 15, "nodev,nosuid,noexec"),
    "/var/log/audit": ("audit", 10, "nodev,nosuid,noexec"),
}

def storage(h, disk, mounted):
    """Moves /home and /var to volumes of a disk, and restarts the host.

    It copies what is there; the old files stay below the new mounts. What services write to
    /var during the copy can be lost, so use it on a new host. On a host that has the
    volumes mounted, it does nothing.

    Args:
      h (host): the host, as root.
      disk (string): the empty disk, best by a name that stays, such as
        "/dev/disk/by-id/ID"; an empty string does nothing.
      mounted (list[string]): the mount points of the host.

    Returns:
      bool: whether it moved them, and so restarted the host.

    Fails:
      When the disk has anything on it, or some of the mount points have a file system
      of their own already.

    Example:
      if storage(h, "/dev/disk/by-id/ID", mounted):
          log.info("restarted", host = h.name)
    """
    missing = [path for path in VOLUMES if path not in mounted]
    if not disk or not missing:
        return False
    if len(missing) != len(VOLUMES):
        fail("%s: some of %s are mounted already: finish it by hand" % (h.name, ", ".join(VOLUMES.keys())))
    pkg.package(h, names = ["lvm2", "tar"])
    cmd.ensure(
        h,
        src = "cis/rocky-9/rules/storage_group.sh",
        args = [disk],
        _name = "volume group",
    )
    for path, (name, share, _) in VOLUMES.items():
        cmd.ensure(
            h,
            check = '[ "$(blkid -o value -s TYPE "/dev/cis/$1")" = ext4 ]',
            script = '[ -e "/dev/cis/$1" ] || lvcreate -q -n "$1" -l "$2%VG" cis; mkfs.ext4 -q "/dev/cis/$1"',
            args = [name, str(share)],
            _name = "volume for " + path,
        )
    cmd.sh(
        h,
        src = "cis/rocky-9/rules/storage_copy.sh",
        args = ["%s=%s" % (name, path) for path, (name, _, _) in VOLUMES.items()],
        _timeout = "1h",
        _name = "copy /home and /var",
    )
    for path, (name, _, options) in VOLUMES.items():
        file.line(
            h,
            path = "/etc/fstab",
            line = "/dev/cis/%s %s ext4 defaults,%s 0 2" % (name, path, options),
            match = "^[^#]\\S*\\s+%s\\s" % path,
        )

    # at once: what is written to the old places from now on is lost
    system.reboot(h)
    return True
