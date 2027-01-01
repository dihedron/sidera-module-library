"""Closes the metadata service of hosts to all but the programs in a configuration.

  sidera course simulate -f fleet.star -p config=guard.yaml -p package=PACKAGE identity-guard/install.star
  sidera course apply -f fleet.star -p config=guard.yaml -p package=PACKAGE identity-guard/install.star

A second run changes nothing. Begin with mode: observe, which is the default: nothing
is refused then.
"""

load("@op//local", "local")
load("//identity-guard/guard.star", "FAMILIES", "install", "settings")
load("//platform/platform.star", "platforms")

REQUIRES = requires(sidera = "[0.18.0,)")

PARAMS = params(
    hosts = param.string(default = "group:identity-guard", doc = "the hosts"),
    config = param.string(doc = "a YAML file of the project: the configuration of identity-guard, in which a process has src, a program of the project, or path, one of the host"),
    package = param.string(doc = "the package: a file of the project, or an address with https://; {arch} stands for amd64 or arm64, and {format} for deb or rpm"),
    checksums = param.string(default = "", doc = "the file checksums.txt of the release, in the project; needed for an address"),
    restart = param.bool(default = False, doc = "a host may restart if its kernel needs a parameter, as on Ubuntu 24.04"),
    batch = param.int(default = 1, doc = "how many hosts at a time; it stops at the first that fail"),
)

def main(ctx):
    """Installs identity-guard, or brings it to the configuration.

    Returns:
      map[string, bool]: by the name of the host, whether something changed.

    Fails:
      As settings() and install() of guard.star. The hosts of the next batches are not
      touched then.
    """
    p = ctx.params
    text = lambda path: local.read(src = path).out.content
    s = settings(yaml.decode(text(p.config)), package = p.package, checksums = text(p.checksums) if p.checksums else "", restart = p.restart)
    hosts = ctx.fleet.select(p.hosts)
    ps = platforms(hosts, FAMILIES, "identity-guard")
    res = serial(hosts, lambda h: install(h, ps[h.name], s), batch = p.batch)
    return {h.name: res[h].value for h in hosts}
