"""Tests of audit.star: how it reads the scan, and the profile of each level.

sidera course test cis/rocky-9
"""

load("//cis/rocky-9/audit.star", "CONTENT", "audit")

SCAN = """pass rule_a
fail rule_c
pass rule_b
fail rule_b2
error rule_d
notapplicable rule_e
"""

def scanned():
    mock.op("pkg.package")
    mock.op("file.directory")
    mock.op("cmd.query", returns = {"stdout": SCAN})
    mock.op("file.fetch")

def test_score(ctx):
    scanned()
    r = audit(host("h1"), 2)
    assert.eq(r["score"], "2 of 4")
    assert.eq(r["failed"], ["rule_b2", "rule_c"])
    assert.eq(r["unknown"], ["rule_d"])

def test_profiles(ctx):
    scanned()
    audit(host("h1"), 1)
    audit(host("h1"), 2)
    assert.eq([c.args["args"][1] for c in mock.calls("cmd.query")], ["cis_server_l1", "cis"])
    assert.eq(mock.calls("cmd.query")[0].args["args"][2], CONTENT)

def test_packages_as_root(ctx):
    scanned()
    audit(host("h1"), 1)
    assert.eq([c.args["name"] for c in mock.calls("pkg.package")], ["openscap-scanner", "scap-security-guide"])
    assert.eq([c.options["_become"] for c in mock.calls("pkg.package")], ["root", "root"])
