"""Virtual machines on LXD from a YAML file (lxd-nodes/nodes.star).

    sidera course apply -p nodes=nodes.yaml -p key=$HOME/.ssh/id_ed25519.pub \\
        -p fleet=fleet/shop.star lxd-nodes/main.star
"""

load("@op//local", "local")
load("//lxd-nodes/nodes.star", "HEADER", "connect", "fleet", "machines", "read")

REQUIRES = requires(sidera = "[0.14.0,)")

PARAMS = params(
    nodes = param.string(doc = "the YAML file that describes the machines"),
    key = param.string(default = "", doc = "a file of public keys, for the nodes with no keys of their own"),
    fleet = param.string(default = "", doc = "the fleet file to write; empty: none"),
    restart = param.bool(default = False, doc = "restart the machines whose changes need it"),
    parallel = param.int(default = 2, doc = "how many machines are made at a time"),
)

def main(ctx):
    p = ctx.params
    spec = read(local.read(src = p.nodes).out.content)
    if p.fleet:
        there = attempt(local.read, src = p.fleet)
        if there.ok and not there.value.out.content.startswith(HEADER):
            fail("fleet: %s is there, and this module did not write it" % p.fleet)
    key = local.read(src = p.key).out.content if p.key else ""
    made = machines(connect(spec), spec, key = key, restart = p.restart, parallel = p.parallel)
    if not all(["host_key" in m for m in made]):
        return None  # simulate: a machine is not there yet
    if p.fleet:
        local.write(dest = p.fleet, content = fleet(made), mode = "0600", overwrite = True)
    return made
