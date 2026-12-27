"""Destroys the library's lab: its machines, project, network and pool. The
confirmation is a parameter, the name of the project (-p
destroy=sidera-modules-lab); the owner key keeps the plugin from removing
what the module lxd-nodes did not make."""

load("@op//lxd", "lxd")
load("//lxd-nodes/nodes.star", "connect", "remove")
load("//machines.star", "MACHINES", "lab_params")

REQUIRES = requires(sidera = "[0.14.0,)", plugins = {"lxd": "[0.6.0,)"})

PARAMS = lab_params(destroy = param.string())

def main(ctx):
    p = ctx.params
    if p.destroy != p.project:
        fail("destroy = %r: give the name of the project, %r, to destroy the lab" % (p.destroy, p.project))
    lx = connect(struct(project = p.project))
    remove(lx, [m["name"] for m in MACHINES])
    lxd.project(lx.server, name = p.project, state = "absent")
    lxd.network(lx.server, name = p.network, state = "absent")
    lxd.storage_pool(lx.server, name = p.pool, state = "absent")
