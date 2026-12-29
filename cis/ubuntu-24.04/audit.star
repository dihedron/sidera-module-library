"""Scores a host against the CIS profile of ComplianceAsCode, with OpenSCAP.

  sidera course apply -f fleet.star -p level=2 cis/ubuntu-24.04/audit.star

The judge shares nothing with the hardening course: another project wrote the
rules and the checks. It installs the scanner, and changes nothing else outside
/var/lib/cis-audit. The full report goes to the record of the run.
"""

load("@op//cmd", "cmd")
load("@op//file", "file")
load("@op//pkg", "pkg")

REQUIRES = requires(sidera = "[0.14.0,)")

TOOLS = tools(
    required = ["mount", "tr", "unshare"],
    provides = provides(packages = ["openscap-scanner", "unzip"], tools = ["oscap", "unzip"]),
)

PARAMS = params(
    hosts = param.string(default = "host:*", doc = "the hosts to score"),
    level = param.int(default = 2, doc = "CIS level: 1 or 2"),
)

# The release of ComplianceAsCode that has the rules.
VERSION = "0.1.83"
# The hash of its archive.
SHA256 = "9537dee6d6a8e64d4869a5d6b3acb2ed0a2748230ac671c9800bc9304621fd03"
# The name of its archive, without .zip.
NAME = "scap-security-guide-" + VERSION
# Where the host keeps the results of the scan.
DIR = "/var/lib/cis-audit"
# Where the rules are, once they are taken out of the archive.
CONTENT = DIR + "/ssg-ubuntu2404-ds.xml"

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
      When the packages or the rules cannot be installed, or the scan takes more than 20
      minutes. A rule that fails is an answer, and not a failure.

    Example:
      log.info(audit(h, 1)["score"], host = h.name)
    """
    h = h.as_user("root")
    pkg.package(h, names = ["openscap-scanner", "unzip"])
    if not file.stat(h, path = CONTENT).out.exists:
        file.directory(h, path = DIR, mode = "0700")
        file.download(
            h,
            url = "https://github.com/ComplianceAsCode/content/releases/download/v%s/%s.zip" % (VERSION, NAME),
            dest = DIR + "/content.zip",
            sha256 = SHA256,
            via = "target",
        )
        cmd.ensure(
            h,
            check = 'test -s "$2"',
            script = 'cd "$1" && unzip -q -j content.zip "*/ssg-ubuntu2404-ds.xml" && rm content.zip',
            args = [DIR, CONTENT],
        )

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
    return parallel(ctx.fleet.select(ctx.params.hosts), lambda h: audit(h, ctx.params.level)).values()
