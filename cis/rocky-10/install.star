"""Hardens Rocky Linux 10 after the CIS Benchmark, server profile, level 1 or 2.

  sidera course apply -f fleet.star -p level=1 cis/rocky-10/install.star
  sidera course apply -f fleet.star -p level=2 -p reboot=true cis/rocky-10/install.star

The rules are those of the CIS Benchmark of Red Hat Enterprise Linux 10 v1.0.1. Try
it on a copy of the host first. It closes every port but that of SSH and tcp_ports,
removes the packages of servers that are not in keep, and lets in by SSH only the
user that connects and ssh_users. At level 2 a host stops when the disk of its
audit logs is full, as CIS asks, and SSH forwards nothing.

The host must have SELinux on, enforcing or permissive. What the course does not
guess, it returns for a person to judge. README.md says why each choice was made.
A second run changes nothing.
"""

load("@op//cmd", "cmd")
load("@op//facts", "facts")
load("@op//system", "system")
load("//cis/rocky-10/rules/access.star", "access")
load("//cis/rocky-10/rules/logging.star", "integrity", "logging")
load("//cis/rocky-10/rules/maintenance.star", "findings", "maintenance")
load("//cis/rocky-10/rules/network.star", "network")
load("//cis/rocky-10/rules/services.star", "services")
load("//cis/rocky-10/rules/setup.star", "setup")
load("//cis/rocky-10/rules/storage.star", "storage")

REQUIRES = requires(sidera = "[0.14.0,)")

TOOLS = tools(
    required = ["getenforce"],
)

PARAMS = params(
    hosts = param.string(default = "host:*", doc = "the hosts to harden"),
    level = param.int(default = 1, doc = "CIS level: 1, or 2 for both"),
    ssh_users = param.list(of = "string", default = [], doc = "users let in by SSH, besides the one that connects"),
    tcp_ports = param.list(of = "int", default = [], doc = "ports to open, besides the one of SSH"),
    keep = param.list(of = "string", default = [], doc = "packages of section 2 that the hosts need, such as nginx"),
    containers = param.bool(default = False, doc = "the hosts run containers: keep forwarding and overlayfs"),
    ntp = param.list(of = "string", default = ["%d.rocky.pool.ntp.org" % i for i in range(4)], doc = "time servers"),
    grub_password_hash = param.string(default = "", doc = "what grub2-mkpasswd-pbkdf2 prints; none: no password"),
    disk = param.string(default = "", doc = "an empty disk for /home and /var (1.1.2); it needs reboot = true"),
    sudo_password_hash = param.string(default = "", doc = "reference to the hash of a password for the user that connects, such as env:HASH; sudo then asks for it, and the fleet needs become_password"),
    root_password_hash = param.string(default = "", doc = "reference to the hash of a password for root, such as env:HASH, for the console"),
    journal_url = param.string(default = "", doc = "the systemd-journal-remote that takes the logs of the hosts, such as https://logs.example.com:19532; none: they stay on the hosts only"),
    reboot = param.bool(default = False, doc = "restart the hosts whose changes need it"),
)

def harden(h, p):
    """Hardens one host, by all the sections of the benchmark.

    With p.disk it restarts the host early, to move /home and /var to that disk; with
    p.reboot it restarts the host at the end, if something waits for it.

    Args:
      h (host): the host. sidera connects to it as a user with sudo, not as root.
      p (struct): the parameters of this course, ctx.params, or a struct with the same
        fields.

    Returns:
      dict: restart_for, the reasons to restart that are left, empty when there are none;
        and left_to_people, a line for each thing that a person must judge.

    Fails:
      Before anything changes: when the host is not Rocky Linux 10, sidera connects as root,
      or SELinux is off. Later: when a step fails, which leaves the host with the steps
      before it done; a second run goes on from there.

    Example:
      left = harden(h, ctx.params)["left_to_people"]
    """
    f = facts.gather(h, subsets = ["os", "mounts", "packages"]).out
    if f.os.id != "rocky" or not f.os.version.startswith("10."):
        fail("%s runs %s %s: this course is for Rocky Linux 10" % (h.name, f.os.id, f.os.version))
    if not h.user or h.user == "root":
        fail("%s: connect as a user with sudo: the course closes SSH to root" % h.name)
    # From here on every operation runs as root.
    h = h.as_user("root")

    # Without SELinux the files have no labels, and the policy would lock
    # everybody out, also the one that a package turns on at the next start.
    if cmd.query(h, script = "getenforce").out.stdout.strip() == "Disabled":
        fail("%s: SELinux is off: start the host once in permissive mode, to label its files, and run this again" % h.name)
    mounted = [m.path for m in f.mounts]

    # first: it copies what the host has
    if storage(h, p.disk, mounted):
        mounted = [m.path for m in facts.gather(h, subsets = ["mounts"]).out.mounts]
    reasons = setup(h, p, mounted)
    services(h, p, f.packages)
    network(h, p)
    access(h, p)
    reasons += logging(h, p)
    maintenance(h)
    integrity(h)
    if reasons and p.reboot:
        system.reboot(h)
        reasons = []
    return {"restart_for": reasons, "left_to_people": findings(h, p, mounted)}

def main(ctx):
    """Hardens the hosts of the parameter, all at the same time.

    Returns:
      map[string, dict]: by the name of the host, what harden() returned.

    Fails:
      When level is not 1 or 2, or disk is given without reboot; or as harden().
    """
    p = ctx.params
    assert_(p.level in [1, 2], "level: want 1 or 2")
    assert_(p.reboot or not p.disk, "disk: it needs reboot = true, /var moves while the host restarts")
    done = parallel(ctx.fleet.select(p.hosts), lambda h: harden(h, p))
    return {h.name: r.value for h, r in done.items()}
