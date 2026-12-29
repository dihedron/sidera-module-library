"""Hardens Ubuntu 26.04 after the CIS Benchmark v1.0.0, server profile, level 1 or 2.

  sidera course apply -f fleet.star -p level=1 cis/ubuntu-26.04/install.star
  sidera course apply -f fleet.star -p level=2 -p reboot=true cis/ubuntu-26.04/install.star

Try it on a copy of the host first. It closes every port but that of SSH and
tcp_ports, removes the packages of servers that are not in keep, and lets in by SSH
only the user that connects and ssh_users. SSH forwards nothing. At level 2 a host
stops when the disk of its audit logs is full, as CIS asks.

What the course does not guess, it returns for a person to judge. README.md says
why each choice was made. A second run changes nothing.
"""

load("@op//facts", "facts")
load("@op//system", "system")
load("//cis/ubuntu-26.04/rules/access.star", "access")
load("//cis/ubuntu-26.04/rules/logging.star", "integrity", "logging")
load("//cis/ubuntu-26.04/rules/maintenance.star", "findings", "maintenance")
load("//cis/ubuntu-26.04/rules/network.star", "network")
load("//cis/ubuntu-26.04/rules/services.star", "services")
load("//cis/ubuntu-26.04/rules/setup.star", "setup")
load("//cis/ubuntu-26.04/rules/storage.star", "storage")

REQUIRES = requires(sidera = "[0.14.0,)")

PARAMS = params(
    hosts = param.string(default = "host:*", doc = "the hosts to harden"),
    level = param.int(default = 1, doc = "CIS level: 1, or 2 for both"),
    ssh_users = param.list(of = "string", default = [], doc = "users let in by SSH, besides the one that connects"),
    tcp_ports = param.list(of = "int", default = [], doc = "ports to open, besides the one of SSH"),
    keep = param.list(of = "string", default = [], doc = "packages of section 2 that the hosts need, such as nginx"),
    containers = param.bool(default = False, doc = "the hosts run containers: keep forwarding and overlayfs"),
    ntp = param.list(of = "string", default = [], doc = "time servers; none: those of Ubuntu, authenticated, and of its pool"),
    apt_https = param.bool(default = True, doc = "have APT read its package sources over HTTPS; false for a mirror that has none"),
    grub_password_hash = param.string(default = "", doc = "what grub-mkpasswd-pbkdf2 prints; none: no password"),
    disk = param.string(default = "", doc = "an empty disk for /home and /var (1.1.2); it needs reboot = true"),
    sudo_password_hash = param.string(default = "", doc = "reference to the hash of a password for the user that connects, such as env:HASH; sudo then asks for it, and the fleet needs become_password"),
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
      Before anything changes: when the host is not Ubuntu 26.04, or sidera connects as root.
      Later: when a step fails, which leaves the host with the steps before it done; a
      second run goes on from there.

    Example:
      left = harden(h, ctx.params)["left_to_people"]
    """
    f = facts.gather(h, subsets = ["os", "mounts", "packages"]).out
    if f.os.id != "ubuntu" or f.os.version != "26.04":
        fail("%s runs %s %s: this course is for Ubuntu 26.04" % (h.name, f.os.id, f.os.version))
    if not h.user or h.user == "root":
        fail("%s: connect as a user with sudo: the course closes SSH to root" % h.name)
    # From here on every operation runs as root.
    h = h.as_user("root")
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
    integrity(h, p.level)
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
