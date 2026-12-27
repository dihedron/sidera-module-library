"""Tests of the courses that make and delete the cluster, against mocked operations."""

load("//lxd-nodes/nodes.star", "read")
load("//patroni-lxd/teardown.star", take_down = "main")
load("//patroni-lxd/uninstall.star", remove = "main")

EXAMPLE = template.render(src = "patroni-lxd/nodes.yaml")

def test_the_example_is_right(ctx):
    spec = read(EXAMPLE)
    assert.eq([(n["name"], n["groups"]) for n in spec.nodes], [("pg1", ["db"]), ("pg2", ["db"]), ("pg3", ["db"])])

def test_teardown_wants_the_name(ctx):
    mock.op("local.read", returns = {"content": EXAMPLE})
    assert.fails(lambda: take_down(struct(params = struct(nodes = "nodes.yaml", project = "shop"))), "is about the project pg, not shop: nothing deleted")

def test_uninstall_wants_the_name(ctx):
    p = struct(hosts = "group:db", scope = "pg", pg_major = "17", data = True, confirm = "")
    assert.fails(lambda: remove(struct(params = p, fleet = struct(select = lambda s: [host("pg1")]))), "for good: give confirm")
