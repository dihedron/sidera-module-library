"""Has the agents of SPIRE prove through LXD which virtual machine they run in.

  lx = reach("shop", remote(url))
  node = lxd_iid(lx, server, agents, "example.org", api = url)
  domain(server, agents, node, settings("example.org"))

The attestor is lxd_iid of https://github.com/dihedron/lxd-spiffe: the agent
writes a proof that only root of its machine can write, and the server reads it
through LXD's API. For that the server has an identity of its own in LXD, with
rights on the machines of one project only. Its key never leaves its machine.
"""

load("@op//cmd", "cmd")
load("@op//file", "file")
load("@op//lxd", "lxd")
load("@op//pkg", "pkg")
load("//spire/spire.star", "CACHE", "attestor", "check", "prepared")

REQUIRES = requires(sidera = "[0.18.0,)", plugins = {"lxd": "[0.8.0,)"})

TOOLS = tools(
    required = ["dpkg", "dpkg-query", "openssl"],
    provides = provides(packages = ["lxd-agent-plugin", "lxd-server-plugin"], tools = ["lxd-agent-plugin", "lxd-server-plugin"]),
)

# The releases of lxd-spiffe that the module knows: the version of the packages, and
# the SHA-256 of each by its name and processor.
PLUGINS = {
    "0.4.3": {
        "package": "1:0.4.3-1",
        "lxd-server-plugin": {
            "amd64": "3ed5e4cad4a987a72d3e59fd2b7325ad431e65b40d3446d461b7c94d14829f9d",
            "arm64": "45f4deb5070a4f24efd6d813c224f4664691ba1b2a74625d29fe068ea46a67b4",
        },
        "lxd-agent-plugin": {
            "amd64": "2a0f95a75986979d6569e6c82abcc508bfa31902904f1e1bd18c3dc5fb304f83",
            "arm64": "f0258c7fc7b8c77b6ca87533b414d62ccbfdeddada482918854c8ee6bb607461",
        },
    },
}
# Where lxd-spiffe publishes a package: the version, the package, the version again and
# the processor.
PACKAGE = "https://github.com/dihedron/lxd-spiffe/releases/download/v%s/%s_%s_linux_%s.deb"
# Where the server keeps the key and the certificate that LXD knows it by.
DIR = "/etc/spire/lxd"
# The description of a group that the module makes in LXD, with its project: a group
# without it is neither changed nor deleted.
MARK = "SPIRE for the project %s, made by the module spire-lxd of sidera-module-library"
# How many machines a group may have rights on. LXD refuses more than 99 rights to one.
GROUP = 90

def reach(project, lxd_args = {}):
    """Opens the LXD of a project, which must be there.

    Args:
      project (string): the project of the machines.
      lxd_args (dict): how to reach an LXD that is not on this machine, as remote()
        of lxd-nodes returns it.

    Returns:
      struct: what the other functions take as lx: project; server, for what is
        outside of the project; and machines, for what is in it.

    Fails:
      When LXD does not answer.

    Example:
      lx = reach("shop", remote("https://10.0.0.5:8443"))
    """
    # Neither has an owner, as lxd-nodes has: an identity or a group of LXD has no
    # configuration to keep a mark in.
    return struct(project = project, server = lxd.connect(**lxd_args), machines = lxd.connect(project = project, **lxd_args))

def _get(endpoint, path):
    """What LXD has at a path; None if there is nothing."""
    out = lxd.query(endpoint, path = path).out
    return json.decode(out.json) if out.exists else None

def _hex(said):
    """The fingerprint in what openssl x509 -fingerprint says, as LXD writes it."""
    return said.strip().partition("=")[2].replace(":", "").lower()

def uuids(lx, hosts):
    """Finds the virtual machine of each host, by its name.

    Args:
      lx (struct): what reach() returned.
      hosts (list[host]): the hosts.

    Returns:
      map[string, string]: by the name of the host, volatile.uuid of its machine: LXD
        gives it, and nobody inside the machine can change it.

    Fails:
      When the project has no such machine, or it is a container.

    Example:
      ids = uuids(lx, agents)
    """
    there = {i["name"]: i for i in _get(lx.machines, "/1.0/instances?recursion=1") or []}
    for h in hosts:
        if h.name not in there:
            fail("spire-lxd: the project %s has no machine %s: a host must have the name of its machine" % (lx.project, h.name))
        if there[h.name]["type"] != "virtual-machine":
            fail("spire-lxd: %s is a container: this module takes virtual machines" % h.name)
    return {h.name: there[h.name]["config"]["volatile.uuid"] for h in hosts}

def fingerprint(lx, server, api):
    """Checks that the server's machine reaches LXD, and that it is the right one.

    Args:
      lx (struct): what reach() returned.
      server (host): the host of the SPIRE Server.
      api (string): the address of LXD's API as seen from there, such as
        "https://10.0.0.5:8443".

    Returns:
      string: the SHA-256 of LXD's certificate, as LXD itself tells it.

    Fails:
      When api is not such an address, nobody answers there, or somebody else does.

    Example:
      pin = fingerprint(lx, server, "https://10.0.0.5:8443")
    """
    where = api.removeprefix("https://").rstrip("/")
    if not api.startswith("https://") or not where or "/" in where:
        fail("spire-lxd: api %r: want https://HOST:PORT" % api)
    if ":" not in where.rpartition("]")[2]:
        where += ":8443"
    want = _get(lx.server, "/1.0")["environment"]["certificate_fingerprint"]
    # A firewall that says nothing would hold it for minutes.
    said = attempt(cmd.query, server, src = "spire-lxd/scripts/reach.sh", args = [where], _timeout = "20s")
    have = _hex(said.value.out.stdout) if said.ok else ""
    if not have:
        fail("spire-lxd: %s does not reach LXD at %s: have LXD listen there (lxc config set core.https_address), and open the port to this machine" % (server.name, where))
    if have != want:
        fail("spire-lxd: at %s, %s finds a server with the certificate %s, and that of LXD is %s" % (where, server.name, have, want))
    return want

def groups_of(trust_domain, project, names):
    """Tells which groups of LXD the server needs, and their rights.

    That is to see the machines of the project, and to read files in those with an
    agent. LXD has no right to read only: this one is to read and write all files.

    Args:
      trust_domain (string): the name of the trust domain.
      project (string): the project of the machines.
      names (list[string]): the machines with an agent.

    Returns:
      map[string, list[dict]]: by the name of the group, its permissions as LXD's API
        has them; one group for each 90 machines.

    Example:
      groups = groups_of("example.org", "shop", ["web-01"])
    """
    out = {}
    names = sorted(names)
    for i in range(0, len(names), GROUP):
        group = "spire-" + trust_domain + ("-%d" % (i // GROUP + 1) if i else "")
        out[group] = [
            {"entity_type": "project", "url": "/1.0/projects/" + project, "entitlement": e}
            for e in ["can_view", "can_view_instances"]
        ] + [
            {"entity_type": "instance", "url": "/1.0/instances/%s?project=%s" % (n, project), "entitlement": "can_access_files"}
            for n in names[i:i + GROUP]
        ]
    return out

def key(server, trust_domain):
    """Has the server's machine make the key by which LXD knows the server.

    Args:
      server (host): the host of the SPIRE Server.
      trust_domain (string): the name of the trust domain.

    Returns:
      struct: pem, the certificate, and fingerprint, its SHA-256. Both are empty in a
        simulation that would make them.

    Example:
      k = key(server, "example.org")
    """
    file.directory(server, path = DIR, owner = "root", group = "spire", mode = "0750", _become = True)
    cmd.ensure(server, src = "spire-lxd/scripts/identity.sh", args = [DIR, "spire", "spire-" + trust_domain], _become = True)
    crt = DIR + "/client.crt"
    pem = cmd.query(server, script = '[ ! -s "$1" ] || cat "$1"', args = [crt], _become = True).out.stdout
    sha = cmd.query(server, script = '[ ! -s "$1" ] || openssl x509 -in "$1" -noout -fingerprint -sha256', args = [crt], _become = True).out.stdout
    return struct(pem = pem, fingerprint = _hex(sha))

def identity(lx, trust_domain, names, k):
    """Gives the server its identity in LXD, with the rights of groups_of().

    Args:
      lx (struct): what reach() returned. It must be allowed to administer LXD.
      trust_domain (string): the name of the trust domain.
      names (list[string]): the machines with an agent. One that is not among them
        any more loses its right.
      k (struct): the certificate, from key().

    Fails:
      When LXD has a group or an identity of the same name that is not of this
      project, or not of this machine.

    Example:
      identity(lx, "example.org", [h.name for h in agents], key(server, "example.org"))
    """
    name, mark = "spire-" + trust_domain, MARK % lx.project
    groups = groups_of(trust_domain, lx.project, names)
    there = {g["name"]: g for g in _get(lx.server, "/1.0/auth/groups?recursion=1") or []}
    for g in groups:
        if g in there and there[g]["description"] != mark:
            fail("spire-lxd: LXD has a group %s that this module did not make for the project %s" % (g, lx.project))
    old = _get(lx.server, "/1.0/auth/identities/tls/" + name)
    if old and k.fingerprint and old["id"] != k.fingerprint:
        fail("spire-lxd: LXD has an identity %s of another machine: delete it with lxc auth identity delete tls/%s, if its SPIRE Server is gone" % (name, name))
    for g in groups:
        lxd.object(lx.server, path = "auth/groups", name = g, body = json.encode({"description": mark, "permissions": groups[g]}))
    if k.pem:
        lxd.object(lx.server, path = "auth/identities/tls", name = name, body = json.encode({"groups": list(groups)}), create_body = json.encode({"certificate": k.pem}))
    # Those of machines that are not there any more.
    for g in there:
        if g not in groups and there[g]["description"] == mark:
            lxd.object(lx.server, path = "auth/groups", name = g, state = "absent")

def identity_there(lx, trust_domain, names, k):
    """Checks an identity that somebody else makes, and says how when it is not right.

    Args:
      lx (struct): what reach() returned.
      trust_domain (string): the name of the trust domain.
      names (list[string]): the machines with an agent.
      k (struct): the certificate, from key().

    Fails:
      When LXD does not know the certificate, or its groups lack a right. The error
      has the commands for an administrator of LXD.

    Example:
      identity_there(lx, "example.org", ["web-01"], key(server, "example.org"))
    """
    wanted = groups_of(trust_domain, lx.project, names)
    have = [i for i in _get(lx.server, "/1.0/auth/identities/tls?recursion=1") or [] if i["id"] == k.fingerprint]
    rights = []
    for g in (have[0]["groups"] or []) if have else []:
        rights += [(r["entity_type"], r["url"], r["entitlement"]) for r in (_get(lx.server, "/1.0/auth/groups/" + g) or {}).get("permissions") or []]
    lines = []
    for g in wanted:
        lacking = [r for r in wanted[g] if (r["entity_type"], r["url"], r["entitlement"]) not in rights]
        if lacking or not have:
            lines.append("lxc auth group create " + g)
        for r in lacking:
            if r["entity_type"] == "project":
                lines.append("lxc auth group permission add %s project %s %s" % (g, lx.project, r["entitlement"]))
            else:
                n = r["url"].removeprefix("/1.0/instances/").partition("?")[0]
                lines.append("lxc auth group permission add %s instance %s %s project=%s" % (g, n, r["entitlement"], lx.project))
    if not have:
        lines.append("lxc auth identity create tls/spire-%s client.crt %s" % (trust_domain, " ".join(["--group " + g for g in wanted])))
    if lines:
        fail("spire-lxd: LXD does not give the SPIRE Server its rights yet. An administrator of LXD runs these, with this client.crt; then run again:\n\n%s\n%s" % ("\n".join(lines), k.pem))

def forget(lx):
    """Deletes from LXD the identity and the groups that identity() made for the project.

    The server cannot check any agent from then on. A second run finds nothing.

    Args:
      lx (struct): what reach() returned.

    Example:
      forget(reach("shop"))
    """
    mine = [g["name"] for g in _get(lx.server, "/1.0/auth/groups?recursion=1") or [] if g["description"] == MARK % lx.project]
    for i in _get(lx.server, "/1.0/auth/identities/tls?recursion=1") or [] if mine else []:
        if i["name"].startswith("spire-") and [g for g in i.get("groups") or [] if g in mine]:
            lxd.object(lx.server, path = "auth/identities/tls", name = i["name"], state = "absent")
    for g in mine:
        lxd.object(lx.server, path = "auth/groups", name = g, state = "absent")

def plugin(h, p, name, version):
    """Installs a package of lxd-spiffe.

    Args:
      h (host): the host.
      p (struct): its platform, from check() of the module spire.
      name (string): "lxd-server-plugin" or "lxd-agent-plugin".
      version (string): the release, one of PLUGINS.

    Fails:
      When the package does not have the hash of the module.

    Example:
      plugin(h, ps[h.name], "lxd-agent-plugin", "0.4.3")
    """
    deb = "%s/%s_%s.deb" % (CACHE, name, version)
    file.directory(h, path = CACHE, mode = "0755", _become = True)
    file.download(h, url = PACKAGE % (version, name, version, p.arch), sha256 = PLUGINS[version][name][p.arch], dest = deb, mode = "0644", _become = True)
    cmd.ensure(h, src = "spire-lxd/scripts/deb.sh", args = [name, PLUGINS[version]["package"], deb], _become = True)

def unplugged(h, name):
    """Removes a package of lxd-spiffe.

    Args:
      h (host): the host.
      name (string): "lxd-server-plugin" or "lxd-agent-plugin".

    Example:
      unplugged(h, "lxd-agent-plugin")
    """
    pkg.package(h, name = name, state = "absent", _become = True)

def lxd_iid(lx, server, agents, trust_domain, api, version = "1.16.1", plugin_version = "0.4.3", server_id = "lxd", own_identity = True):
    """Prepares the attestor lxd_iid: the identity in LXD, and the packages on the hosts.

    Args:
      lx (struct): what reach() returned.
      server (host): the host of the SPIRE Server.
      agents (list[host]): the hosts with an agent: each has the name of its machine.
      trust_domain (string): the name of the trust domain.
      api (string): the address of LXD's API as the server's machine sees it.
      version (string): the release of SPIRE that comes next, which is checked here
        first.
      plugin_version (string): the release of lxd-spiffe, one of PLUGINS.
      server_id (string): a name for this LXD, which is part of the SPIFFE ID of every
        agent. Another one gives all of them other IDs.
      own_identity (bool): whether to make the identity in LXD. Without it somebody
        else does, and this only checks it.

    Returns:
      struct: the attestor, for domain() of the module spire. The SPIFFE ID of an
        agent ends in /spire/agent/lxd_iid/SERVER_ID/UUID.

    Fails:
      Before anything changes: as check() of spire, uuids() and fingerprint(). Later:
      as identity() or identity_there().

    Example:
      node = lxd_iid(lx, server, agents, "example.org", api = "https://10.0.0.5:8443")
    """
    if plugin_version not in PLUGINS:
        fail("spire-lxd: plugin_version %r: this module knows %s" % (plugin_version, ", ".join(PLUGINS)))
    if not server_id or not server_id.replace("-", "").isalnum():
        fail("spire-lxd: server_id %r: want letters, digits and -" % server_id)
    ps = check(server, agents, version)
    ids = uuids(lx, agents)
    pin = fingerprint(lx, server, api)
    prepared(server, ps[server.name], "spire-server")
    k = key(server, trust_domain)
    if own_identity:
        identity(lx, trust_domain, list(ids), k)
    elif k.pem:
        identity_there(lx, trust_domain, list(ids), k)
    plugin(server, ps[server.name], "lxd-server-plugin", plugin_version)
    join([spawn(plugin, h, ps[h.name], "lxd-agent-plugin", plugin_version) for h in agents])
    return attestor(
        "lxd_iid",
        server = {
            "proof_mode": "file_pull",
            "policy": [{"allow_privileged": False, "deny_config_keys": ["raw.apparmor", "raw.idmap", "raw.lxc", "raw.qemu"]}],
            "servers": [{server_id: [{
                "url": api, "client_cert_file": DIR + "/client.crt", "client_key_file": DIR + "/client.key",
                "server_cert_fingerprint": "sha256:" + pin, "projects": [lx.project],
            }]}],
        },
        agents = {h.name: {"claim": [{"project": lx.project}]} for h in agents},
        ids = {n: "/spire/agent/lxd_iid/%s/%s" % (server_id, ids[n]) for n in ids},
        # Only what nobody who may edit a machine can change: no profile, no user.* key.
        selectors = ["lxd_iid:server:" + server_id, "lxd_iid:project:" + lx.project],
        server_cmd = "/usr/bin/lxd-server-plugin",
        agent_cmd = "/usr/bin/lxd-agent-plugin",
        # The server reads the proof through LXD's agent, which has to be there first.
        after = ["lxd-agent"],
    )

def lxd_of(config):
    """Reads from the configuration of a SPIRE Server which LXD it asks.

    Args:
      config (dict): the configuration, from config_of() of the module spire.

    Returns:
      struct: server_id and project; both are empty when it is not of this module.

    Example:
      project = lxd_of(config_of(server, "spire-server")).project
    """
    for node in config.get("plugins", {}).get("NodeAttestor", []):
        for servers in node.get("lxd_iid", {}).get("plugin_data", {}).get("servers", []):
            for id in servers:
                return struct(server_id = id, project = servers[id][0]["projects"][0])
    return struct(server_id = "", project = "")
