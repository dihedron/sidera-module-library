r"""Makes a DevStack, a small OpenStack cloud for development and tests, on one machine.

  sidera course apply -p nodes=nodes.yaml lxd-nodes/setup.star
  sidera course apply -f fleet.star devstack/install.star

The first course makes the machine, for which nodes.yaml of this module is an
example. The second one takes half an hour or so the first time. What a client needs
is then in secrets/devstack: connection.json, credential.secret and ca.crt. A second
run changes nothing.

To take it away, delete the machine: lxd-nodes/teardown.star.
"""

load("//devstack/devstack.star", "BRANCH", "devstack", "devstack_settings")
load("@op//local", "local")

REQUIRES = requires(sidera = "[0.18.0,)")

PARAMS = params(
    host = param.string(default = "group:devstack", doc = "the machine: one host with Ubuntu 24.04 and nothing else on it"),
    branch = param.string(default = BRANCH, doc = "the branch of DevStack"),
    project = param.string(default = "sidera", doc = "the project for the tests, and the name of its user"),
    images = param.string(default = "", doc = "a YAML file of the project with more images: by name, url and sha256"),
    extra = param.string(default = "", doc = "a file of the project with more lines for local.conf"),
    name = param.string(default = "devstack", doc = "the directory in secrets for what this DevStack gives back"),
    secrets = param.string(default = "secrets", doc = "the directory of the project for what the course makes"),
)

def main(ctx):
    """Makes the DevStack.

    Returns:
      struct: as devstack() of devstack.star: where the cloud is, and the ID of the
        application credential.

    Fails:
      When host selects none or several; as devstack_settings() and devstack().
    """
    p = ctx.params
    hosts = [h for h in ctx.fleet.select(p.host)]
    if len(hosts) != 1:
        fail("devstack: %r selects %d hosts: it takes one" % (p.host, len(hosts)))
    read = lambda f: local.read(src = f).out.content
    return devstack(hosts[0], devstack_settings(
        branch = p.branch, project = p.project, images = yaml.decode(read(p.images)) if p.images else {},
        extra = read(p.extra) if p.extra else "", name = p.name, secrets = p.secrets
    ))
