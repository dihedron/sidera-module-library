r"""Makes an OpenBao cluster on the hosts of the fleet, in two steps.

There are two, as the key shares go through people.

1. Install, start and initialize. The encrypted result is written into the
   project, at init (default openbao-init.json):

     sidera course apply -f fleet.star -p pgp_keys=pgp openbao/install.star

   pgp is a directory of the project with root.b64, the key that the root token
   is encrypted for, and share-1.b64 ... share-N.b64, one for each holder of a
   key share (gpg --export KEYID | base64 -w0).

2. Each holder decrypts their share. Then unseal, and wait for the cluster:

     sidera course apply -f fleet.star \
         -p 'unseal_keys=["env:K1", "env:K2", "env:K3"]' openbao/install.star:open

It makes the certificates: the CA is in secrets/openbao-NAME, and each host keeps
a key of its own. With -p tls=pki it takes yours: pki is a directory of the
project with ca.crt, and NAME.crt and NAME.key for each member, whose certificate
names its address and 127.0.0.1.

A change to a cluster that serves restarts one member after another. Each comes
back sealed: give unseal_keys to the first step too, or unseal it when the course
asks for it. cluster.star does the work.
"""

load("@op//local", "local")
load("//openbao/cluster.star", "VERSION", "cluster", "init", "ready", "settings", "unseal")

REQUIRES = requires(sidera = "[0.18.0,)")

PARAMS = params(
    hosts = param.string(default = "group:bao", doc = "the members: 3 or 5 hosts; the first is initialized"),
    tls = param.string(default = "", doc = "directory of the project with ca.crt, NAME.crt and NAME.key; empty: the course makes them"),
    secrets = param.string(default = "secrets", doc = "the directory of the project for the CA that the course makes"),
    name = param.string(default = "openbao", doc = "the name of the cluster"),
    version = param.string(default = VERSION, doc = "OpenBao's release"),
    pgp_keys = param.string(default = "", doc = "directory of the project with root.b64 and share-N.b64; empty: no init"),
    shares = param.int(default = 5, doc = "the number of key shares, of share-N.b64 files"),
    threshold = param.int(default = 3, doc = "the key shares that unseal"),
    init = param.string(default = "openbao-init.json", doc = "file of the project for the encrypted result of init"),
    unseal_keys = param.list(of = "string", default = [], doc = "references of the key shares, such as env:K1: for the entry open, and for a change that restarts members"),
)

def members(ctx):
    """Reads the hosts and the settings from the parameters, for both steps.

    Args:
      ctx (ctx): the context of the run.

    Returns:
      tuple: the list of the members, and what settings() of cluster.star returned.

    Fails:
      When a file is missing in tls.

    Example:
      hosts, s = members(ctx)
    """
    p = ctx.params
    hosts = [h for h in ctx.fleet.select(p.hosts)]
    read = lambda f: local.read(src = p.tls + "/" + f).out.content
    # The key goes as a reference: only the operation that writes it reads the file.
    given = dict(
        ca = read("ca.crt"),
        certs = {h.name: read(h.name + ".crt") for h in hosts},
        keys = {h.name: secret("file:%s/%s.key" % (p.tls, h.name)) for h in hosts},
    ) if p.tls else {}
    return hosts, settings(version = p.version, cluster_name = p.name, secrets = p.secrets, **given)

def main(ctx):
    """Installs and starts the members, and initializes the cluster if it has PGP keys.

    The members are sealed then: open() is the next step.

    Returns:
      optional[string]: the file of the project with the encrypted result; None without
        pgp_keys, and in a simulation of a new cluster.

    Fails:
      As cluster() and init() of cluster.star; or when the file is there with another
      content, which is not replaced.
    """
    p = ctx.params
    hosts, s = members(ctx)
    if not cluster(hosts, s, [secret(k) for k in p.unseal_keys]) or not p.pgp_keys:
        return None
    read = lambda f: local.read(src = p.pgp_keys + "/" + f).out.content.strip()
    result = init(hosts[0], [read("share-%d.b64" % i) for i in range(1, p.shares + 1)], read("root.b64"), threshold = p.threshold)
    # Without overwrite: the result of another cluster must not be lost.
    local.write(dest = p.init, content = result, mode = "0600")
    return p.init

def open(ctx):
    """Unseals the members, and waits for the cluster.

    Args:
      ctx (ctx): the context of the run.

    Returns:
      string: the name of the active member.

    Fails:
      When unseal_keys is empty, or the shares are too few.

    Example:
      active = open(ctx)
    """
    p = ctx.params
    hosts, _ = members(ctx)
    if not p.unseal_keys:
        fail("openbao: give the key shares with -p 'unseal_keys=[\"REF\", \"REF\", ...]'")
    unseal(hosts, [secret(r) for r in p.unseal_keys])
    return retry(lambda: ready(hosts), attempts = 60, delay = "2s")
