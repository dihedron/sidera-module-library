"""Scores a host against the CIS profile of ComplianceAsCode, with OpenSCAP.

  sh cis/ubuntu-26.04/content.sh .
  sidera course apply -f fleet.star -p level=2 cis/ubuntu-26.04/audit.star

The judge shares nothing with the hardening course: another project wrote the
rules and the checks. No release of that project has the rules of Ubuntu 26.04 yet,
so content.sh builds them from one commit, and the course takes the file. It installs
the scanner, and changes nothing else outside /var/lib/cis-audit. The full report goes
to the record of the run.
"""

load("@op//cmd", "cmd")
load("@op//file", "file")
load("@op//pkg", "pkg")

REQUIRES = requires(sidera = "[0.14.0,)")

TOOLS = tools(
    required = ["mount", "tr", "unshare"],
    provides = provides(packages = ["openscap-scanner"], tools = ["oscap"]),
)

PARAMS = params(
    hosts = param.string(default = "host:*", doc = "the hosts to score"),
    level = param.int(default = 2, doc = "CIS level: 1 or 2"),
    content = param.string(default = "ssg-ubuntu2604-ds.xml", doc = "the rules: the file of the project that content.sh made"),
)

# Where the host keeps the results of the scan.
DIR = "/var/lib/cis-audit"
# Where the rules are on the host.
CONTENT = DIR + "/ssg-ubuntu2604-ds.xml"

def audit(h, level, content):
    """Scores one host.

    A scan takes some minutes.

    Args:
      h (host): the host. sidera connects to it as a user with sudo.
      level (int): the CIS level, 1 or 2.
      content (string): the file of the project with the rules, which content.sh makes.

    Returns:
      dict: passed, the number of rules; failed, their names; unknown, the names of those
        that the scanner could not judge; and score, such as "279 of 279". Rules that do
        not apply to the host count nowhere.

    Fails:
      When the project has no such file, the scanner cannot be installed, or the scan takes
      more than 20 minutes. A rule that fails is an answer, and not a failure.

    Example:
      log.info(audit(h, 1, "ssg-ubuntu2604-ds.xml")["score"], host = h.name)
    """
    h = h.as_user("root")
    pkg.package(h, name = "openscap-scanner")
    file.directory(h, path = DIR, mode = "0700")
    file.copy(h, src = content, dest = CONTENT, mode = "0600")

    # 2: some rules failed, which is an answer
    out = cmd.query(
        h,
        src = "cis/scripts/audit_scan.sh",
        args = [DIR, "cis_level%d_server" % level, CONTENT],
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
    assert_(ctx.params.level in [1, 2], "level: want 1 or 2")
    return parallel(ctx.fleet.select(ctx.params.hosts), lambda h: audit(h, ctx.params.level, ctx.params.content)).values()
