"""An OpenBao cluster on integrated storage (Raft), over TLS, and its
management: initialization, unsealing, policies, secrets engines and auth
methods. Debian, RHEL-like, Alpine, FreeBSD, OpenBSD and NetBSD hosts, in any
mix; three or five members.

    cluster(hosts, settings(...))
    result = init(hosts[0], pgp_keys = [...], root_token_pgp_key = "...")
    unseal(hosts, [secret("..."), ...])
    active = ready(hosts)
    policy(hosts[0], token, "app", hcl)

Certificates and keys are given as their contents (keys as secrets), not as
paths: a module from Git reads the files of its own repository, not those of
the project that loads it. Nothing secret is written in the clear: init
encrypts the key shares and the root token for PGP keys.
"""

load("@op//cmd", "cmd")
load("@op//file", "file")
load("@op//http", "http")
load("@op//local", "local")
load("@op//pkg", "pkg")
load("@op//user", "user")
load("//platform/platform.star", "daemon", "platforms", "running")

REQUIRES = requires(sidera = "[0.13.0,)")

TOOLS = tools(
    required = ["grep", "mktemp", "sleep", "uname"],
    optional = ["pkg", "pkg_info"],
    provides = provides(packages = ["curl", "tar"], tools = ["bao", "curl", "tar"]),
)

HOME = "/opt/openbao"
ETC = "/etc/openbao"
INIT = ETC + "/init"
CACHE = "/var/cache/openbao"
FAMILIES = ["debian", "redhat", "alpine", "freebsd", "openbsd", "netbsd"]

def settings(ca, certs, keys, version = "2.7.4", cluster_name = "openbao", api_port = 8200, cluster_port = 8201, ui = False):
    """What a cluster needs.

    ca: the PEM of the CA that signed the members' certificates.
    certs, keys: by host name, the PEM of each member's certificate (for its
      address and 127.0.0.1) and its key, a secret.
    version: OpenBao's release, checked against its published checksums.
    """
    return struct(ca = ca, certs = certs, keys = keys, version = version, cluster_name = cluster_name,
                  api_port = api_port, cluster_port = cluster_port, ui = ui)

def sha256_of(sums, file):
    """The hash of file in a checksums listing; fails without one."""
    for line in sums.splitlines():
        f = line.split()
        if len(f) == 2 and f[1] == file:
            return f[0]
    fail("no published SHA-256 for %s" % file)

def cluster(hosts, s):
    """Installs and starts OpenBao on each host, each joining the others.
    The members start sealed: init, then unseal."""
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
    """The name of the release's archive for the platform p."""
    return "openbao_%s_%s_%s.tar.gz" % (version, p.kernel, p.arch)

def member(h, p, s, url, sha, hcl, peers):
    # a BSD has its own tar
    for name in ["curl", "tar"] if p.kernel == "linux" else ["curl"]:
        pkg.package(h, name = name, _become = True)
    user.group(h, name = "openbao", system = True, _become = True)
    user.user(h, name = "openbao", group = "openbao", system = True, home = HOME, shell = p.nologin, create_home = False, _become = True)
    file.directory(h, path = CACHE, mode = "0755", _become = True)
    archive = CACHE + "/" + url.split("/")[-1]
    file.download(h, url = url, sha256 = sha, dest = archive, mode = "0644", _become = True)
    program = cmd.ensure(h, src = "openbao/scripts/install.sh", args = [s.version, archive], _become = True)
    if p.kernel != "linux":  # no BSD has /opt
        file.directory(h, path = "/opt", owner = "root", group = p.root_group, mode = "0755", _become = True)
    # root writes in these, so they are root's. tls is open to all, for the
    # CA that status() reads: the key keeps a mode of its own
    for d in [HOME, HOME + "/tls"]:
        file.directory(h, path = d, owner = "root", group = p.root_group, mode = "0755", _become = True)
    file.directory(h, path = ETC, owner = "root", group = "openbao", mode = "0750", _become = True)
    file.directory(h, path = HOME + "/data", owner = "openbao", group = "openbao", mode = "0700", _become = True)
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
    running(h, p, "openbao", restart = any(changed))
    retry(lambda: status(h, s.api_port), attempts = 60, delay = "1s")

def status(h, port = 8200):
    """The server's status on h (bao status), as a dict: initialized,
    sealed, ha_enabled, is_self... It needs no token."""
    r = cmd.query(h, script = "BAO_ADDR=https://127.0.0.1:$1 BAO_CACERT=/opt/openbao/tls/ca.crt bao status -format=json",
                  args = [str(port)], ok_codes = [0, 2])
    return json.decode(r.out.stdout)

def init(h, pgp_keys, root_token_pgp_key, threshold = 3, port = 8200):
    """Initializes the cluster on h, once, and returns bao operator init's
    JSON: the key shares, each encrypted for one of pgp_keys, and the root
    token, encrypted for root_token_pgp_key. The keys are base64-encoded
    public keys (gpg --export KEYID | base64 -w0). A copy stays on h, in
    /etc/openbao/init/result.json, readable by root only. Write the result
    in the project with local.write: none of it is in the clear."""
    if threshold < 1 or threshold > len(pgp_keys):
        fail("openbao: a threshold of %d with %d key shares" % (threshold, len(pgp_keys)))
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
    return cmd.query(h, script = "cat \"$1\"", args = [result], _become = True).out.stdout

def unseal(hosts, keys, port = 8200):
    """Unseals each host in turn with the key shares, secrets in the clear
    (decrypted by their holders): at least the threshold of them."""
    env = {"KEY_%d" % (i + 1): k for i, k in enumerate(keys)}
    for h in hosts:
        # a member joins the cluster once the first one is unsealed: until
        # then it is not initialized, and refuses the shares
        retry(lambda: joined(h, port), attempts = 60, delay = "2s")
        cmd.ensure(h, src = "openbao/scripts/unseal.sh", args = [str(len(keys))], env = {"PORT": str(port)}, secret_env = env, _become = True)

def joined(h, port = 8200):
    """Fails until h is initialized: for a member that joins, once it has."""
    if not status(h, port).get("initialized"):
        fail("openbao: %s has not joined the cluster yet" % h.name)

def ready(hosts, port = 8200):
    """The name of the active member once every member is initialized,
    unsealed and in the cluster; fails before. Retry it."""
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
    """Writes the ACL policy name, when its text differs."""
    cmd.ensure(h, src = "openbao/scripts/policy.sh", args = [name], env = {"POLICY": hcl, "PORT": str(port)},
               secret_env = {"BAO_TOKEN": token}, _become = True)

def secrets_engine(h, token, path, type, port = 8200):
    """Enables a secrets engine (kv-v2, transit, pki...) at path, once."""
    cmd.ensure(h, src = "openbao/scripts/enable.sh", args = ["secrets", path, type], env = {"PORT": str(port)},
               secret_env = {"BAO_TOKEN": token}, _become = True)

def auth_method(h, token, path, type, port = 8200):
    """Enables an auth method (approle, jwt, ldap, userpass...) at path, once."""
    cmd.ensure(h, src = "openbao/scripts/enable.sh", args = ["auth", path, type], env = {"PORT": str(port)},
               secret_env = {"BAO_TOKEN": token}, _become = True)
