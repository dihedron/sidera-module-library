"""Makes a cluster of k3s on the hosts of the fleet.

  sidera course apply -f fleet.star k3s/install.star

The servers are the group k3s-server, and the agents k3s-agent, which may be empty
or missing. The course makes the tokens of the cluster, in secrets/k3s-NAME: keep
them, as no snapshot can be restored without. A second run changes nothing, and one
with more hosts or other settings brings the cluster to them. k3s.star does the work.
"""

load("//k3s/k3s.star", "cluster", "settings")
load("//k3s/ops.star", "hashed", "kubeconfig", "members")

REQUIRES = requires(sidera = "[0.18.0,)")

# What a token parameter has when none is given: it names no file.
MADE = "file:made-by-the-course"

PARAMS = params(
    servers = param.string(default = "group:k3s-server", doc = "the servers: 1, 3 or 5 hosts"),
    agents = param.string(default = "group:k3s-agent", doc = "the agents; empty: none"),
    name = param.string(default = "k3s", doc = "the name of the cluster"),
    version = param.string(default = "", doc = "k3s's release, such as 1.37.4; empty: the newest that the module knows, or what the cluster has"),
    hashes = param.list(of = "string", default = [], doc = "for a release that the module does not know: amd64=SHA256, arm64=SHA256, with airgap amd64-images=SHA256 too"),
    address = param.string(default = "", doc = "a name or address of the API that survives a server, such as a load balancer's"),
    disable = param.list(of = "string", default = [], doc = "parts to leave out: local-storage, metrics-server, servicelb, traefik"),
    encrypt = param.bool(default = False, doc = "encrypt the traffic between nodes, with WireGuard"),
    taint = param.bool(default = False, doc = "keep workloads off the servers"),
    pods = param.string(default = "10.42.0.0/16", doc = "the network of the pods; it cannot change later"),
    services = param.string(default = "10.43.0.0/16", doc = "the network of the services; it cannot change later"),
    snapshots = param.string(default = "0 */12 * * *", doc = "when etcd is saved, as in cron"),
    keep = param.int(default = 5, doc = "how many snapshots each server keeps"),
    config = param.string(default = "{}", doc = "other settings of k3s, as a JSON object; no secrets"),
    airgap = param.bool(default = False, doc = "bring the images of k3s's own parts too, for hosts without a way to the internet"),
    small = param.bool(default = False, doc = "take hosts with less memory than k3s asks for"),
    token = param.secret(default = MADE, doc = "the token of the servers; left out: one is made"),
    agent_token = param.secret(default = MADE, doc = "the token of the agents; left out: one is made"),
    secrets = param.string(default = "secrets", doc = "the directory of the project for what the course makes"),
    kubeconfig = param.string(default = "", doc = "a file of the project for the administrator's kubeconfig, which is full access; empty: it stays on the servers"),
    backup_taken = param.bool(default = False, doc = "when one server becomes several: a backup is there"),
)

def main(ctx):
    """Makes the cluster, or brings it to the parameters.

    Returns:
      string: the address of the API.

    Fails:
      As cluster() of k3s.star.
    """
    p = ctx.params
    servers, agents = members(ctx)
    given = lambda s: None if s.ref == MADE else s
    api = cluster(servers, agents, settings(
        name = p.name, version = p.version, hashes = hashed(p.hashes), address = p.address, disable = p.disable, encrypt = p.encrypt, taint = p.taint,
        pods = p.pods, services = p.services, snapshots = p.snapshots, keep = p.keep, config = json.decode(p.config), airgap = p.airgap, small = p.small,
        token = given(p.token), agent_token = given(p.agent_token), secrets = p.secrets, backup_taken = p.backup_taken,
    ))
    if p.kubeconfig:
        kubeconfig(servers, p.kubeconfig, p.address)
    return api
