"""Scores a host against the CIS profile of ComplianceAsCode, with OpenSCAP.

The judge shares nothing with the hardening course: another project wrote the
rules and the checks. The full report goes to the record of the run.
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

VERSION = "0.1.83"
SHA256 = "9537dee6d6a8e64d4869a5d6b3acb2ed0a2748230ac671c9800bc9304621fd03"
NAME = "scap-security-guide-" + VERSION
DIR = "/var/lib/cis-audit"
CONTENT = DIR + "/ssg-ubuntu2404-ds.xml"

def audit(h, level):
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
        src = "cis/ubuntu-24.04/audit_scan.sh",
        args = [DIR, str(level), CONTENT],
        _timeout = "20m",
    ).out.stdout
    file.fetch(h, path = DIR + "/report.html")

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
    assert_(ctx.params.level in [1, 2], "level: want 1 or 2")
    return parallel(ctx.fleet.select(ctx.params.hosts), lambda h: audit(h, ctx.params.level)).values()
