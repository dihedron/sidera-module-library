"""Makes an OpenBao cluster of three or five members, and manages it.

The cluster keeps its data itself (integrated storage, Raft) and speaks TLS only.
The hosts run Debian, a RHEL-like system, Alpine, FreeBSD, OpenBSD or NetBSD, in
any mix. The steps, of which the first run needs them all:

  cluster(hosts, settings(ca, certs, keys))
  result = init(hosts[0], pgp_keys, root_token_pgp_key)
  unseal(hosts, [secret("env:K1"), secret("env:K2"), secret("env:K3")])
  active = retry(lambda: ready(hosts), attempts = 60, delay = "2s")
  policy(hosts[0], token, "app", hcl)

Certificates and keys are given as their contents (keys as secrets), not as
paths: a module from Git reads the files of its own repository, not those of
the project that loads it. Nothing secret is written in the clear: init()
encrypts the key shares and the root token for PGP keys.
"""

load("@op//cmd", "cmd")
load("@op//file", "file")
load("@op//http", "http")
load("@op//local", "local")
load("@op//pkg", "pkg")
load("@op//user", "user")
load("//platform/platform.star", "daemon", "places", "platforms", "running")

REQUIRES = requires(sidera = "[0.13.0,)")

TOOLS = tools(
    required = ["grep", "mktemp", "sleep", "uname"],
    optional = ["pkg", "pkg_info"],
    provides = provides(packages = ["curl", "tar"], tools = ["bao", "curl", "tar"]),
)

# Where a member keeps its data, its certificate and its key.
HOME = "/opt/openbao"
# Where a member keeps its configuration.
ETC = "/etc/openbao"
# Where the first member keeps the encrypted result of init().
INIT = ETC + "/init"
# Where a host keeps the archives it downloaded, so that it does so once.
CACHE = "/var/cache/openbao"
# The families of systems that the module supports.
FAMILIES = ["debian", "redhat", "alpine", "freebsd", "openbsd", "netbsd"]

def settings(ca, certs, keys, version = "2.7.4", cluster_name = "openbao", api_port = 8200, cluster_port = 8201, ui = False):
    """Collects what a cluster needs, for cluster().

    Args:
      ca (string): the PEM of the CA that signed the certificates of the members.
      certs (map[string, string]): by the name of the host, the PEM of each member's
        certificate, for its address and 127.0.0.1.
      keys (map[string, secret]): by the name of the host, the key of each.
      version (string): the release, checked against its published checksums.
      cluster_name (string): the name of the cluster, which its status shows.
      api_port (int): the port of the API, for the clients and the members.
      cluster_port (int): the port for the members only.
      ui (bool): whether to serve OpenBao's web pages too.

    Returns:
      struct: the settings, with a field for each argument.

    Example:
      s = settings(
          ca = read("ca.crt"),
          certs = {h.name: read(h.name + ".crt") for h in hosts},
          keys = {h.name: secret("file:pki/%s.key" % h.name) for h in hosts},
      )
    """
    return struct(ca = ca, certs = certs, keys = keys, version = version, cluster_name = cluster_name,
                  api_port = api_port, cluster_port = cluster_port, ui = ui)

def sha256_of(sums, file):
    """Finds the hash of a file in a listing of checksums.

    Args:
      sums (string): the listing.
      file (string): the file.

    Returns:
      string: the hash.

    Fails:
      When the listing does not have the file.

    Example:
      sha256_of(sums, "openbao_2.7.4_linux_amd64.tar.gz")
    """
    for line in sums.splitlines():
        f = line.split()
        if len(f) == 2 and f[1] == file:
            return f[0]
    fail("no published SHA-256 for %s" % file)

def cluster(hosts, s):
    """Installs and starts OpenBao on each host, or brings it to its settings.

    The members are sealed when they start, and answer nobody: init() follows on a
    new cluster, and then unseal(). On a cluster that is there, a change such as a
    new certificate or release restarts each member in turn, and each comes back
    sealed: until unseal() the cluster serves nobody, so choose the time. A second
    run changes nothing.

    Args:
      hosts (list[host]): the members: 3 or 5.
      s (struct): what settings() returned.

    Fails:
      Before anything changes: for another number of hosts, a host without a
      certificate or a key, a system that is not supported, a release that is not
      there, or a host that has OpenBao from a package. Later: when a server does not
      answer within a minute; the next hosts are not touched then.

    Example:
      cluster(hosts, settings(ca, certs, keys))
    """
    if len(hosts) not in [3, 5]:
        fail("openbao: %d hosts: a cluster has 3 or 5" % len(hosts))
    for h in hosts:
        if h.name not in s.certs or h.name not in s.keys:
            fail("openbao: no certificate or key for %s" % h.name)
    ps = platforms(hosts, FAMILIES, "openbao")
    # a package's service and program would stand next to the module's own
    packaged = ["%s (%s)" % (h.name, f) for h in hosts for f in [cmd.query(h, src = "openbao/scripts/packaged.sh").out.stdout.strip()] if f]
    if packaged:
        fail("openbao: %s: OpenBao is installed from a package, which this module does not manage: on each member, stop the service, then remove the package but not its data (apt-get remove, never purge); /opt/openbao/data keeps the data" % ", ".join(packaged))
    # Asked from the controller; only the archives are downloaded by the hosts.
    base = "https://github.com/openbao/openbao/releases/download/v" + s.version
    sums = http.get(url = base + "/checksums.txt").out.body
    # every archive's hash is known before any host changes
    archives = {h.name: archive(s.version, ps[h.name]) for h in hosts}
    shas = {a: sha256_of(sums, a) for a in archives.values()}
    hcl = local.read(src = "openbao/templates/openbao.hcl").out.content
    for h in hosts:
        a = archives[h.name]
        member(h, ps[h.name], s, base + "/" + a, shas[a], hcl, [p.address for p in hosts if p.name != h.name])

def archive(version, p):
    """Gives the name of the archive of a release for a platform.

    Args:
      version (string): the release.
      p (struct): the platform, from platforms().

    Returns:
      string: the name of the file.

    Example:
      archive("2.7.4", ps[h.name])   # "openbao_2.7.4_linux_amd64.tar.gz"
    """
    return "openbao_%s_%s_%s.tar.gz" % (version, p.kernel, p.arch)

def member(h, p, s, url, sha, hcl, peers):
    """Installs OpenBao on one member, and starts it, sealed.

    Args:
      h (host): the member.
      p (struct): its platform, from platforms().
      s (struct): what settings() returned.
      url (string): the archive for this platform.
      sha (string): its SHA-256.
      hcl (string): the template of the configuration.
      peers (list[string]): the addresses of the other members, which it joins.

    Fails:
      When the archive has another hash, or the server does not answer within a
      minute.

    Example:
      member(h, ps[h.name], s, url, sha, hcl, ["192.0.2.12", "192.0.2.13"])
    """
    # a BSD has its own tar
    for name in ["curl", "tar"] if p.kernel == "linux" else ["curl"]:
        pkg.package(h, name = name, _become = True)
    # The user that OpenBao runs as; nobody logs in as it.
    user.group(h, name = "openbao", system = True, _become = True)
    user.user(h, name = "openbao", group = "openbao", system = True, home = HOME, shell = p.nologin, create_home = False, _become = True)
    file.directory(h, path = CACHE, mode = "0755", _become = True)
    # The program of the release. A server that runs keeps its own until it restarts.
    archive = CACHE + "/" + url.split("/")[-1]
    file.download(h, url = url, sha256 = sha, dest = archive, mode = "0644", _become = True)
    program = cmd.ensure(h, src = "openbao/scripts/install.sh", args = [s.version, archive], _become = True)
    places(h, p, ["/opt"])
    # root writes in these, so they are root's. tls is open to all, for the
    # CA that status() reads: the key keeps a mode of its own
    for d in [HOME, HOME + "/tls"]:
        file.directory(h, path = d, owner = "root", group = p.root_group, mode = "0755", _become = True)
    # OpenBao reads its settings and cannot change them, and nobody else reads its
    # data.
    file.directory(h, path = ETC, owner = "root", group = "openbao", mode = "0750", _become = True)
    file.directory(h, path = HOME + "/data", owner = "openbao", group = "openbao", mode = "0700", _become = True)
    # What the server reads when it starts: the program, the certificates, the settings
    # and the service. Any of them that changes asks for a restart.
    changed = [
        program.changed,
        file.content(h, path = HOME + "/tls/ca.crt", data = s.ca, mode = "0644", _become = True).changed,
        file.content(h, path = HOME + "/tls/tls.crt", data = s.certs[h.name], mode = "0644", _become = True).changed,
        file.content(h, path = HOME + "/tls/tls.key", secret_data = s.keys[h.name], mode = "0600", owner = "openbao", _become = True).changed,
        file.content(h, path = ETC + "/openbao.hcl", mode = "0640", group = "openbao", _become = True, data = template.render(
            hcl, name = h.name, address = h.address, peers = peers, cluster_name = s.cluster_name,
            api_port = s.api_port, cluster_port = s.cluster_port, ui = "true" if s.ui else "false")).changed,
        file.content(h, path = ETC + "/openbao.env", mode = "0644", _become = True,
                     data = "BAO_ADDR=https://127.0.0.1:%d\nBAO_CACERT=%s/tls/ca.crt\n" % (s.api_port, HOME)).changed,
        daemon(h, p, "openbao", description = "OpenBao", command = "/usr/local/bin/bao", args = ["server", "-config=" + ETC + "/openbao.hcl"],
               user = "openbao", env_file = ETC + "/openbao.env", notify = True, nofile = 65536),
    ]
    # Then wait until it answers, sealed or not.
    running(h, p, "openbao", restart = any(changed))
    retry(lambda: status(h, s.api_port), attempts = 60, delay = "1s")

def status(h, port = 8200):
    """Asks the server of a host how it is.

    It needs no token, and changes nothing. A server that is sealed answers too.

    Args:
      h (host): the member.
      port (int): the port of the API.

    Returns:
      dict: what bao status gives: initialized, sealed, ha_enabled, is_self (whether
        this is the active member), version and more.

    Fails:
      When the server does not answer.

    Example:
      if status(h)["sealed"]:
          log.warn("sealed", host = h.name)
    """
    r = cmd.query(h, script = "BAO_ADDR=https://127.0.0.1:$1 BAO_CACERT=/opt/openbao/tls/ca.crt bao status -format=json",
                  args = [str(port)], ok_codes = [0, 2])
    return json.decode(r.out.stdout)

def init(h, pgp_keys, root_token_pgp_key, threshold = 3, port = 8200):
    """Initializes a new cluster, once, and gives the encrypted key shares.

    It makes the key that protects the data, in shares, and the first token, which
    may do everything. Each share is encrypted for the PGP key of one holder, and the
    token for one more key, so nothing in the result is in the clear. A copy of it
    stays on the host, in /etc/openbao/init/result.json, for root only. On a cluster
    that is initialized already it changes nothing, and gives that copy again.

    Whoever loses too many shares loses the data: keep the result in the project,
    with local.write.

    Args:
      h (host): the member to initialize; the others join it.
      pgp_keys (list[string]): the public PGP keys of the holders, one share for each,
        as gpg --export KEYID | base64 -w0 prints them.
      root_token_pgp_key (string): the public key for the token, in the same form.
      threshold (int): how many shares unseal a member.
      port (int): the port of the API.

    Returns:
      string: the JSON of bao operator init.

    Fails:
      When threshold is more than the shares; or when the cluster was initialized from
      another host or by hand, and h has no result to give.

    Example:
      result = init(hosts[0], [read("share-%d.b64" % i) for i in range(1, 6)], read("root.b64"))
      local.write(dest = "openbao-init.json", content = result, mode = "0600")
    """
    if threshold < 1 or threshold > len(pgp_keys):
        fail("openbao: a threshold of %d with %d key shares" % (threshold, len(pgp_keys)))
    # The public keys go into files, which is how bao takes them.
    file.directory(h, path = INIT, mode = "0700", _become = True)
    files = []
    for i, k in enumerate(pgp_keys):
        f = "%s/share-%d.b64" % (INIT, i + 1)
        file.content(h, path = f, data = k, mode = "0600", _become = True)
        files.append(f)
    root = INIT + "/root.b64"
    file.content(h, path = root, data = root_token_pgp_key, mode = "0600", _become = True)
    result = INIT + "/result.json"
    cmd.ensure(h, src = "openbao/scripts/init.sh", env = {"PORT": str(port)},
               args = [str(len(pgp_keys)), str(threshold), result, ",".join(files), root], _become = True)
    # Read back from the host, so that a second run gives the same.
    return cmd.query(h, script = "cat \"$1\"", args = [result], _become = True).out.stdout

def unseal(hosts, keys, port = 8200):
    """Unseals each member, one after the other, with the key shares.

    A member that is not sealed is left alone. The shares go to the API of each
    member on the member itself, and are in no command line and no file.

    Args:
      hosts (list[host]): the members; the one that init() had comes first on a new
        cluster, as the others join only when it is unsealed.
      keys (list[secret]): the shares, which their holders have decrypted: at least
        as many as the threshold.
      port (int): the port of the API.

    Fails:
      When a member has not joined the cluster within two minutes, or is still sealed
      after all the shares.

    Example:
      unseal(hosts, [secret("env:K1"), secret("env:K2"), secret("env:K3")])
    """
    env = {"KEY_%d" % (i + 1): k for i, k in enumerate(keys)}
    for h in hosts:
        # a member joins the cluster once the first one is unsealed: until
        # then it is not initialized, and refuses the shares
        retry(lambda: joined(h, port), attempts = 60, delay = "2s")
        cmd.ensure(h, src = "openbao/scripts/unseal.sh", args = [str(len(keys))], env = {"PORT": str(port)}, secret_env = env, _become = True)

def joined(h, port = 8200):
    """Fails until a member is initialized, which one that joins is once it has.

    Args:
      h (host): the member.
      port (int): the port of the API.

    Fails:
      While it has not joined: use it with retry().

    Example:
      retry(lambda: joined(h), attempts = 60, delay = "2s")
    """
    if not status(h, port).get("initialized"):
        fail("openbao: %s has not joined the cluster yet" % h.name)

def ready(hosts, port = 8200):
    """Fails unless the cluster is whole.

    That is when every member is initialized and unsealed, and one of them is active.
    Use it with retry(), to wait for the cluster.

    Args:
      hosts (list[host]): the members.
      port (int): the port of the API.

    Returns:
      string: the name of the active member.

    Fails:
      When a member is sealed or has not joined; the error names it.

    Example:
      active = retry(lambda: ready(hosts), attempts = 60, delay = "2s")
    """
    active = []
    for h in hosts:
        st = status(h, port)
        if not st.get("initialized") or st.get("sealed"):
            fail("openbao: %s is not initialized and unsealed yet" % h.name)
        if st.get("is_self"):
            active.append(h.name)
    if len(active) != 1:
        fail("openbao: %d active members" % len(active))
    return active[0]

def policy(h, token, name, hcl, port = 8200):
    """Writes a policy, if its text is another.

    Args:
      h (host): a member that is unsealed.
      token (secret): a token that may write policies.
      name (string): the policy.
      hcl (string): its text.
      port (int): the port of the API.

    Fails:
      When the token may not, or the text is malformed.

    Example:
      policy(hosts[0], token, "app", 'path "kv/data/app/*" { capabilities = ["read"] }')
    """
    cmd.ensure(h, src = "openbao/scripts/policy.sh", args = [name], env = {"POLICY": hcl, "PORT": str(port)},
               secret_env = {"BAO_TOKEN": token}, _become = True)

def secrets_engine(h, token, path, type, port = 8200):
    """Enables a secrets engine, once.

    One that is there stays as it is.

    Args:
      h (host): a member that is unsealed.
      token (secret): a token that may do so.
      path (string): where the engine answers, such as "kv".
      type (string): the engine, such as "kv-v2", "transit" or "pki".
      port (int): the port of the API.

    Fails:
      When the token may not, or another type is at that path.

    Example:
      secrets_engine(hosts[0], token, "kv", "kv-v2")
    """
    cmd.ensure(h, src = "openbao/scripts/enable.sh", args = ["secrets", path, type], env = {"PORT": str(port)},
               secret_env = {"BAO_TOKEN": token}, _become = True)

def auth_method(h, token, path, type, port = 8200):
    """Enables a way to log in, once.

    One that is there stays as it is; its settings are for the course to write.

    Args:
      h (host): a member that is unsealed.
      token (secret): a token that may do so.
      path (string): where the method answers, such as "approle".
      type (string): the method, such as "approle", "jwt", "ldap" or "userpass".
      port (int): the port of the API.

    Fails:
      When the token may not, or another type is at that path.

    Example:
      auth_method(hosts[0], token, "approle", "approle")
    """
    cmd.ensure(h, src = "openbao/scripts/enable.sh", args = ["auth", path, type], env = {"PORT": str(port)},
               secret_env = {"BAO_TOKEN": token}, _become = True)
