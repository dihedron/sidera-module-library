"""Deletes for good all that lxd-nodes/setup.star made from a file, with the data.

  sidera course apply -p project=shop lxd-nodes/teardown.star

That is the machines, their disks, the project and the network, and the hosts in
the fleet file. The pool stays, and so does the SSH key in secrets/, which opens
nothing any more.
"""

load("@op//local", "local")
load("//lxd-nodes/nodes.star", "connect", "read", "remote", "teardown", "unset")

REQUIRES = requires(sidera = "[0.18.0,)")

PARAMS = params(
    nodes = param.string(default = "nodes.yaml", doc = "the YAML file that describes the machines"),
    project = param.string(doc = "the LXD project of the file, to confirm"),
    fleet = param.string(default = "fleet.star", doc = "the fleet file that setup.star wrote, which is emptied; empty: none"),
    url = param.string(default = "", doc = "the address of LXD's API, such as https://10.0.0.5:8443; empty: the LXD of this machine"),
    tls = param.string(default = "secrets/lxd", doc = "with url: the directory with client.crt, client.key and server.crt"),
)

def main(ctx):
    """Deletes everything, once the name of the project confirms it.

    Fails:
      When project is not the one of the file, or something there is not of this
      module; nothing is deleted then.
    """
    reader = lambda f: local.read(src = f).out.content
    spec = read(reader(ctx.params.nodes))
    # The name is typed by hand: a wrong file must not delete the machines of another
    # project.
    if ctx.params.project != spec.project:
        fail("%s is about the project %s, not %s: nothing deleted" % (ctx.params.nodes, spec.project, ctx.params.project))
    teardown(connect(spec, **remote(ctx.params.url, ctx.params.tls)), spec)
    if ctx.params.fleet:
        unset(spec, reader, ctx.params.fleet)
