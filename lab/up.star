"""Builds the library's lab, or completes a partial one, and starts it: its
storage pool, then the network, the project and the machines, which the module
lxd-nodes makes. run.sh runs it in a project with a copy of that module, and
takes the fleet file from there."""

load("@op//local", "local")
load("@op//lxd", "lxd")
load("//lxd-nodes/nodes.star", "OWNER", "check", "connect", "fleet", "machines")
load("//machines.star", "chosen", "lab_params")

REQUIRES = requires(sidera = "[0.14.0,)", plugins = {"lxd": "[0.6.0,)"})

PARAMS = lab_params(
    key = param.string(doc = "the file of the lab's public key"),
    only = param.list(of = "string", default = [], doc = "the groups to build; empty: all"),
)

def main(ctx):
    p = ctx.params
    lxd.storage_pool(lxd.connect(owner = OWNER), name = p.pool, driver = p.pool_driver, source = p.storage)
    spec = check({
        "project": p.project,
        "pool": {"name": p.pool},
        "network": {"name": p.network, "subnet": p.subnet + ".0/24"},
        "defaults": {"cpus": p.cpus, "memory": p.memory, "disk": p.disk},
        "nodes": [
            {"name": m["name"], "image": m["image"], "address": "%s.%d" % (p.subnet, m["host"]), "disk": m.get("disk", p.disk), "groups": m["groups"]}
            for m in chosen(p.only)
        ],
    })
    made = machines(connect(spec), spec, key = local.read(src = p.key).out.content, restart = True)
    local.write(dest = "fleet.star", content = fleet(made), mode = "0600", overwrite = True)
    return [m["name"] for m in made]
