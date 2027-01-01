"""Brings another version of identity-guard to hosts; the configuration stays.

  sidera course apply -f fleet.star -p package=PACKAGE identity-guard/upgrade.star

The policies stay in force meanwhile.
"""

load("@op//local", "local")
load("//identity-guard/guard.star", "FAMILIES", "settings", "software", "status")
load("//platform/platform.star", "platforms")

REQUIRES = requires(sidera = "[0.18.0,)")

PARAMS = params(
    hosts = param.string(default = "group:identity-guard", doc = "the hosts"),
    package = param.string(doc = "the package: a file of the project, or an address with https://; {arch} stands for amd64 or arm64, and {format} for deb or rpm"),
    checksums = param.string(default = "", doc = "the file checksums.txt of the release, in the project; needed for an address"),
    batch = param.int(default = 1, doc = "how many hosts at a time; it stops at the first that fail"),
)

def main(ctx):
    """Upgrades the hosts, batch by batch.

    Returns:
      map[string, string]: by the name of the host, the version that it had.

    Fails:
      When a host does not have identity-guard, when the package does not have its
      checksum, and when the service ran before and does not afterwards.
    """
    p = ctx.params
    s = settings({}, package = p.package, checksums = local.read(src = p.checksums).out.content if p.checksums else "")
    hosts = ctx.fleet.select(p.hosts)
    ps = platforms(hosts, FAMILIES, "identity-guard")

    def one(h):
        had = status(h)
        if not had.version:
            fail("identity-guard: %s does not have it: apply install.star" % h.name)
        if software(h, ps[h.name], s) and had.running and not status(h).running:
            fail("identity-guard: %s: the service does not run with the new version; the policies of before are in force" % h.name)
        return had.version

    res = serial(hosts, one, batch = p.batch)
    return {h.name: res[h].value for h in hosts}
