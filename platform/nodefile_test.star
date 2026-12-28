"""Tests of platform/nodefile.star against mocked operations.

sidera course test platform
"""

load("@std//dicts.star", "merge")
load("//platform/nodefile.star", "ACCOUNT", "check_account", "check_disks", "check_fields", "check_text", "check_types", "fleet_text", "key_pair", "user_data")

KEY = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5 me@example"

def refused(want, function, *args, **kwargs):
    r = attempt(function, *args, **kwargs)
    assert.true(not r.ok, "not refused: want " + want)
    assert.true(want in str(r.error), "%s: want %s" % (r.error, want))
    return str(r.error)

def node(**fields):
    return merge(ACCOUNT, {"keys": [KEY]}, fields)

def test_texts(ctx):
    check_text("n", "name", "web-01")
    check_text("n", "keys", KEY, pattern = "key")
    refused("as a host name", check_text, "n", "name", "web_01")
    refused("as a host name", check_text, "n", "name", "web-01\nx")
    refused("an absolute path", check_text, "n", "mount", "/srv/../etc")
    error = refused("an OpenSSH public key", check_text, "n", "key", "-----BEGIN PRIVATE")
    assert.true("BEGIN" not in error, "the error has the key")

def test_fields_and_types(ctx):
    check_fields("n", {"a": 1}, ["a", "b"])
    refused("unknown field", check_fields, "n", {"c": 1}, ["a", "b"])
    refused("want fields", check_fields, "n", ["a"], ["a"])
    check_types("n", {"cpus": 2}, {"cpus": "int"})
    refused("a number", check_types, "n", {"cpus": "2"}, {"cpus": "int"})

def test_account(ctx):
    check_account("n", node(timezone = "Europe/Rome", packages = ["curl"], groups = ["web"]))
    for bad, want in [
        ({"user": "root"}, "not root"),
        ({"become": "su"}, "sudo or doas"),
        ({"timezone": "../etc"}, "a time zone"),
        ({"packages": ["--force"]}, "a name of a package"),
        ({"groups": "web"}, "a list"),
        ({"vars": []}, "fields"),
    ]:
        refused(want, check_account, "n", node(**bad))

def test_disks(ctx):
    shared = [{"name": "data", "size": "1GiB", "mount": "/srv"}, {"name": "spare", "size": "1TiB"}]
    out = check_disks("n", shared)
    assert.eq(out[0]["filesystem"], "ext4")
    assert.true("filesystem" not in out[1])
    assert.true("filesystem" not in shared[0], "the defaults of the nodes were changed")
    for bad, want in [
        ([{"name": "root", "size": "1GiB"}], "the machine's own"),
        ([{"name": "a", "size": "1GiB"}, {"name": "a", "size": "1GiB"}], "there twice"),
        ([{"name": "a", "size": "1GiB", "mount": "/x"}, {"name": "b", "size": "1GiB", "mount": "/x"}], "there twice"),
        ([{"name": "a", "size": "1GiB", "filesystem": "xfs"}], "without mount"),
        ([{"name": "a", "size": "1"}], "a size"),
    ]:
        refused(want, check_disks, "n", bad, taken = ["root"])

def test_user_data(ctx):
    text = user_data(node(become = "doas", timezone = "UTC", cloud_init = {"packages": ["jq"], "package_update": False}))
    assert.true(text.startswith("#cloud-config\n"))
    data = yaml.decode(text)
    assert.eq(data["packages"][0], "doas")
    assert.eq(data["packages"][-1], "jq")
    assert.eq(data["package_update"], False)
    assert.eq(data["timezone"], "UTC")
    assert.eq(data["ssh_pwauth"], False)
    assert.eq(data["users"][0]["ssh_authorized_keys"], [KEY])
    assert.eq(data["runcmd"][0][-2:], ["deploy", "doas"])

def test_fleet_text(ctx):
    one = {"name": "a", "address": "10.0.0.1", "user": "deploy", "become": "sudo", "groups": ["web"], "vars": {"x": "\""}, "host_key": KEY}
    text = fleet_text([one, dict(one, name = "b", jump = "bastion", ssh_key = secret("file:secrets/ssh"))], "# mine\n")
    lines = text.splitlines()
    assert.eq(lines[0], "# mine")
    assert.eq(text.count("group("), 1)
    assert.true("jump" not in lines[-2] and "ssh_key" not in lines[-2])
    assert.true(lines[-1].endswith("jump = \"bastion\", ssh_key = secret(\"file:secrets/ssh\"))"), lines[-1])

def test_key_pair(ctx):
    mock.op("local.write", returns = {})
    mock.op("local.ssh_key", returns = {"public_key": KEY})
    pair = key_pair("keys", "shop")
    assert.eq(pair.public, KEY)
    assert.eq(pair.private.ref, "file:keys/ssh")
