"""Deletes the machines for good, with the CA, and the identity of SPIRE in LXD.

  sidera course apply -p nodes=nodes.yaml -p project=spire -p url=https://10.0.0.5:8443 spire-lxd/teardown.star

The LXD project and the network of the file go too, and the hosts in the fleet
file. The SSH key and the certificate for LXD stay in secrets/.
"""

load("@op//local", "local")
load("//lxd-nodes/nodes.star", "connect", "read", "remote", "teardown", "unset")
load("//spire-lxd/lxd.star", "forget", "reach")

REQUIRES = requires(sidera = "[0.18.0,)")

PARAMS = params(
    nodes = param.string(default = "nodes.yaml", doc = "the YAML file that describes the machines"),
    project = param.string(doc = "the LXD project of the file, to confirm"),
    url = param.string(default = "", doc = "the address of LXD's API, such as https://10.0.0.5:8443; empty: the LXD of this machine"),
    tls = param.string(default = "secrets/lxd", doc = "with url: the directory with client.crt, client.key and server.crt"),
    identity = param.bool(default = True, doc = "delete the identity of the SPIRE Server from LXD; false: somebody else made it"),
)

def main(ctx):
    """Deletes everything, once the name of the project confirms it.

    Fails:
      When project is not the one of the file, or something there is not of
      lxd-nodes; no machine is deleted then.
    """
    p = ctx.params
    reader = lambda f: local.read(src = f).out.content
    spec = read(reader(p.nodes))
    if p.project != spec.project:
        fail("%s is about the project %s, not %s: nothing deleted" % (p.nodes, spec.project, p.project))
    args = remote(p.url, p.tls)
    if p.identity:
        forget(reach(spec.project, args))
    teardown(connect(spec, **args), spec)
    unset(spec, reader)
