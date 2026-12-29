"""Scores a host against the CIS profile of ComplianceAsCode, with OpenSCAP.

  sidera course apply -f fleet.star -p level=2 cis/rocky-10/audit.star

The judge shares nothing with the hardening course: another project wrote the
rules and the checks, and Rocky Linux packages them. It installs the scanner, and
changes nothing else outside /var/lib/cis-audit. The full report goes to the record
of the run.
"""

load("@op//cmd", "cmd")
load("@op//file", "file")
load("@op//pkg", "pkg")

REQUIRES = requires(sidera = "[0.14.0,)")

TOOLS = tools(
    required = ["mount", "tr", "unshare"],
    provides = provides(packages = ["openscap-scanner", "scap-security-guide"], tools = ["oscap"]),
)

PARAMS = params(
    hosts = param.string(default = "host:*", doc = "the hosts to score"),
    level = param.int(default = 2, doc = "CIS level: 1 or 2"),
)

# Where the host keeps the results of the scan.
DIR = "/var/lib/cis-audit"
# Where the package puts the rules.
CONTENT = "/usr/share/xml/scap/ssg/content/ssg-rl10-ds.xml"
# The name of the profile of each level.
PROFILES = {1: "cis_server_l1", 2: "cis"}

def audit(h, level):
    """Scores one host.

    A scan takes some minutes.

    Args:
      h (host): the host. sidera connects to it as a user with sudo.
      level (int): the CIS level, 1 or 2.

    Returns:
      dict: passed, the number of rules; failed, their names; unknown, the names of those
        that the scanner could not judge; and score, such as "279 of 279". Rules that do
        not apply to the host count nowhere.

    Fails:
      When the packages cannot be installed, or the scan takes more than 20 minutes. A rule
      that fails is an answer, and not a failure.

    Example:
      log.info(audit(h, 1)["score"], host = h.name)
    """
    h = h.as_user("root")
    pkg.package(h, names = ["openscap-scanner", "scap-security-guide"])
    file.directory(h, path = DIR, mode = "0700")

    # 2: some rules failed, which is an answer
    out = cmd.query(
        h,
        src = "cis/scripts/audit_scan.sh",
        args = [DIR, PROFILES[level], CONTENT],
        _timeout = "20m",
    ).out.stdout
    # Into the record of the run, on the controller.
    file.fetch(h, path = DIR + "/report.html")

    # Each line is a result and the name of a rule.
    rules = {}
    for line in out.splitlines():
        result, rule = line.split(" ", 1)
        rules.setdefault(result, []).append(rule)
    passed, failed = len(rules.get("pass", [])), sorted(rules.get("fail", []))
    return {
        "passed": passed,
        "failed": failed,
        "unknown": sorted(rules.get("error", []) + rules.get("unknown", [])),
        "score": "%d of %d" % (passed, passed + len(failed)),
    }

def main(ctx):
    """Scores the hosts of the parameter, all at the same time.

    Returns:
      list[dict]: what audit() returned for each host.

    Fails:
      When level is not 1 or 2; or as audit().
    """
    assert_(ctx.params.level in PROFILES, "level: want 1 or 2")
    return parallel(ctx.fleet.select(ctx.params.hosts), lambda h: audit(h, ctx.params.level)).values()
