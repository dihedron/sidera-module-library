r"""Makes virtual machines on LXD from a YAML file.

  sidera course apply -p nodes=nodes.yaml -p key=$HOME/.ssh/id_ed25519.pub \
      -p fleet=fleet/shop.star lxd-nodes/main.star

It makes the machines that are not there and completes the others, waits until
they accept SSH, and writes a fleet file for the courses that come later. A
second run changes nothing. What a file may hold is in the manual.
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
    """Makes the machines of the file, and writes their fleet file.

    Returns:
      optional[list[dict]]: what host() takes for each machine; None in a simulation
        that has machines to make.

    Fails:
      When the file is not right, or as machines() of nodes.star. When the fleet file
      is there and this module did not write it; nothing is made then.
    """
    p = ctx.params
    spec = read(local.read(src = p.nodes).out.content)
    if p.fleet:
        # Looked at first: finding out after the machines are made would be late.
        there = attempt(local.read, src = p.fleet)
        if there.ok and not there.value.out.content.startswith(HEADER):
            fail("fleet: %s is there, and this module did not write it" % p.fleet)
    key = local.read(src = p.key).out.content if p.key else ""
    # All the work is here: the pool, the network, the project and the machines.
    made = machines(connect(spec), spec, key = key, restart = p.restart, parallel = p.parallel)
    if not all(["host_key" in m for m in made]):
        return None  # simulate: a machine is not there yet
    if p.fleet:
        # Only its owner reads it: it has the variables of the hosts.
        local.write(dest = p.fleet, content = fleet(made), mode = "0600", overwrite = True)
    return made
