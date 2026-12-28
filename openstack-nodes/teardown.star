"""Deletes for good all that openstack-nodes/setup.star made from a file, with the data.

  sidera course apply -p project=shop openstack-nodes/teardown.star

That is the servers, their disks, ports and floating IPs, the security group and
the network, and the hosts in the fleet file. The SSH key in secrets/ stays, and
opens nothing any more.
"""

load("@op//local", "local")
load("//openstack-nodes/nodes.star", "connect", "read", "teardown", "unset")

REQUIRES = requires(sidera = "[0.19.0,)")

PARAMS = params(
    nodes = param.string(default = "nodes.yaml", doc = "the YAML file that describes the servers"),
    project = param.string(doc = "the project of the file, to confirm"),
    fleet = param.string(default = "fleet.star", doc = "the fleet file that setup.star wrote, which is emptied; empty: none"),
)

def main(ctx):
    """Deletes everything, once the name of the project confirms it.

    Fails:
      When project is not the one of the file; nothing is deleted then.
    """
    reader = lambda f: local.read(src = f).out.content
    spec = read(reader(ctx.params.nodes))
    # The name is typed by hand: a wrong file must not delete the servers of another
    # project.
    if ctx.params.project != spec.project:
        fail("%s is about the project %s, not %s: nothing deleted" % (ctx.params.nodes, spec.project, ctx.params.project))
    teardown(connect(spec), spec)
    if ctx.params.fleet:
        unset(spec, reader, ctx.params.fleet)
