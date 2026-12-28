"""Tests of audit.star: how it reads the scan, and the content it gives the host.

sidera course test cis/ubuntu-26.04
"""

load("//cis/ubuntu-26.04/audit.star", "CONTENT", "audit")

SCAN = """pass rule_a
fail rule_c
pass rule_b
fail rule_b2
error rule_d
notapplicable rule_e
"""

def scanned():
    mock.op("pkg.package")
    mock.op("file.directory", changed = True)
    mock.op("file.copy", changed = True)
    mock.op("cmd.query", returns = {"stdout": SCAN})
    mock.op("file.fetch")

def test_score(ctx):
    scanned()
    r = audit(host("h1"), 2, "rules.xml")
    assert.eq(r["score"], "2 of 4")
    assert.eq(r["failed"], ["rule_b2", "rule_c"])
    assert.eq(r["unknown"], ["rule_d"])
    assert.eq(mock.calls("cmd.query")[0].args["args"], ["/var/lib/cis-audit", "cis_level2_server", CONTENT])

def test_content_of_the_project(ctx):
    scanned()
    audit(host("h1"), 1, "rules.xml")
    copied = mock.calls("file.copy")
    assert.eq([(c.args["src"], c.args["dest"]) for c in copied], [("rules.xml", CONTENT)])

def test_as_root(ctx):
    scanned()
    audit(host("h1"), 1, "rules.xml")
    assert.eq([c.options["_become"] for c in mock.calls("pkg.package") + mock.calls("file.copy")], ["root", "root"])
