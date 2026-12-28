"""DevStack on one machine: a small OpenStack cloud to develop and test against.

It has Keystone, Nova, Neutron, Glance, Cinder and Placement, all over TLS, with a
project, its user and an application credential for the tests. It is no cloud for
real work: DevStack has one password for everything and no upgrades. The machine is
its own: lxd-nodes makes one, and deletes it when DevStack is no longer needed.
"""

load("@op//cmd", "cmd")
load("@op//facts", "facts")
load("@op//file", "file")
load("@op//local", "local")
load("@op//pkg", "pkg")
load("@op//service", "service")
load("@op//user", "user")
load("//certs/certs.star", "password")

REQUIRES = requires(sidera = "[0.18.0,)")

TOOLS = tools(
    required = ["grep", "mktemp", "sha256sum", "sleep", "systemctl", "tail", "tr", "visudo"],
    provides = provides(packages = ["ca-certificates", "curl", "git", "iproute2", "iptables", "jq"], tools = ["curl", "git", "jq"]),
)

# The branch of DevStack when none is given: the newest stable one that the module
# was tried with.
BRANCH = "stable/2026.2"

# The public network, where the floating IPs are.
FLOATING = "172.24.4.0/24"

# The address of the machine in the public network, which it routes.
GATEWAY = "172.24.4.1"

# On the machine: the certificates that sign those of the APIs.
CA = "/opt/stack/data/CA/int-ca/ca-chain.pem"
# What DevStack was made with, local.conf without its passwords.
CONF = "/etc/sidera-devstack/conf"
# What stack.sh leaves when it ends well.
STACKED = "/opt/stack/.sidera-stacked"
# The ID of the application credential.
CREDENTIAL = "/etc/sidera-devstack/credential"

def devstack_settings(branch = BRANCH, project = "sidera", images = {}, extra = "", name = "devstack", secrets = "secrets"):
    """Checks the settings of a DevStack.

    Args:
      branch (string): the branch of DevStack, such as "stable/2026.2".
      project (string): the project for the tests, and the name of its user.
      images (map[string, dict]): more images for Glance, in the format qcow2: by name,
        a dict with url, over https, and sha256. DevStack brings CirrOS.
      extra (string): more lines for local.conf, after those of the module. They are
        shown in the events, so they are no place for a secret.
      name (string): the directory in secrets for what this DevStack gives back.
      secrets (string): the directory of the project for secrets.

    Returns:
      struct: the settings, for devstack().

    Fails:
      When a setting is not in the right form.

    Example:
      s = devstack_settings(project = "shop-test")
    """
    for what, value, pattern in [
        ("branch", branch, r"[a-z]+(/[0-9]{4}\.[12])?"),
        ("project", project, r"[a-z][a-z0-9-]{0,62}"),
        ("name", name, r"[a-z][a-z0-9-]{0,62}"),
    ]:
        if not re.match("^(" + pattern + ")$", value):
            fail("devstack: %s %r is not in the right form" % (what, value))
    if project in ("admin", "demo", "service", "alt_demo", "invisible_to_admin"):
        fail("devstack: the project %s is DevStack's own" % project)
    for image, i in images.items():
        if not re.match("^[A-Za-z0-9][A-Za-z0-9._-]*$", image):
            fail("devstack: the image name %r is not in the right form" % image)
        if type(i) != "dict" or sorted(i) != ["sha256", "url"]:
            fail("devstack: the image %s needs url and sha256, and nothing else" % image)
        if not i["url"].startswith("https://"):
            fail("devstack: the image %s must come over https" % image)
        if not re.match("^[0-9a-f]{64}$", i["sha256"]):
            fail("devstack: the image %s: sha256 is not a SHA-256" % image)
    return struct(branch = branch, project = project, images = images, extra = extra, name = name, dir = secrets + "/" + name)

def local_conf(address, extra, password):
    """Writes DevStack's configuration, local.conf.

    Args:
      address (string): the IPv4 address of the machine, on which the APIs answer.
      extra (string): more lines, at the end.
      password (any): the password of admin, of the services, of the database and
        of the message queue: a secret, or a text to show in its place.

    Returns:
      any: the text, a secret when the password is one.

    Example:
      shown = local_conf("10.0.0.10", "", "hidden")
    """
    return template.render(local.read(src = "devstack/templates/local.conf").out.content,
                           address = address, extra = extra, password = password, floating = FLOATING, gateway = GATEWAY)

def devstack(h, s):
    """Makes a DevStack on a machine, or completes it.

    The first run takes half an hour or so, nearly all of it in DevStack's stack.sh.
    That goes on when the connection is lost, and the next run waits for it. A second
    run changes nothing.

    In secrets, in the directory of the name, it leaves what a client needs: ca.crt,
    the CA of the APIs; credential.secret; and connection.json, with what it returns.
    The passwords are there too: admin.password, and user.password of the project's user.

    Args:
      h (host): the machine: Ubuntu 24.04 with nothing else on it, and its IPv4
        address as h.address. The user that connects must be able to become root.
      s (struct): what devstack_settings() returned.

    Returns:
      struct: auth_url, region, project, user and credential_id, the ID of the
        application credential; or None in a simulation of a machine without DevStack.

    Fails:
      When the machine runs another system or has no IPv4 address; when it has a
      DevStack of other settings, which only a new machine can change; when stack.sh
      fails, with the end of its log.

    Example:
      cloud = devstack(h, devstack_settings())
      log.info(cloud.auth_url)
    """
    os = facts.gather(h, subsets = ["os"]).out.os
    if os.id != "ubuntu" or os.version != "24.04":
        fail("devstack: %s runs %s %s: it takes Ubuntu 24.04" % (h.name, os.id, os.version))
    if not re.match(r"^[0-9]+(\.[0-9]+){3}$", h.address):
        fail("devstack: the address of %s in the fleet must be IPv4, not %r" % (h.name, h.address))
    # what the settings make, without the password: a change of it after stack.sh has
    # run would do nothing, so it is refused
    shown = "# branch %s\n%s" % (s.branch, local_conf(h.address, s.extra, "(hidden)"))
    stacked = file.stat(h, path = STACKED).out.exists
    if stacked and file.read(h, path = CONF).out.text != shown:
        fail("devstack: %s has a DevStack of other settings (branch, extra or address): delete the machine and make it again" % h.name)

    at = struct(dir = s.dir)
    admin, member, credential = [password(at, n) or "not made yet" for n in ["admin.password", "user.password", "credential.secret"]]
    pkg.package(h, names = ["ca-certificates", "curl", "git", "iproute2", "iptables", "jq"], _become = True)
    if not stacked:
        # the user as DevStack's own create-stack-user.sh makes it; Apache reads its home
        file.directory(h, path = "/etc/sidera-devstack", mode = "0755", _become = True)
        user.user(h, name = "stack", home = "/opt/stack", shell = "/bin/bash", _become = True)
        if _simulated(h, "/opt/stack"):
            return None
        file.directory(h, path = "/opt/stack", owner = "stack", group = "stack", mode = "0755", _become = True)
        file.content(h, path = "/etc/sudoers.d/50_stack_sh", data = "stack ALL=(ALL) NOPASSWD:ALL\n", mode = "0440", validate = ["visudo", "-cf", "{}"], _become = True)
        cmd.ensure(h, src = "devstack/scripts/source.sh", args = [s.branch], _become = "stack", _timeout = "10m")
        if _simulated(h, "/opt/stack/devstack"):
            return None
        file.content(h, path = "/opt/stack/devstack/local.conf", secret_data = local_conf(h.address, s.extra, admin),
                     mode = "0600", _become = "stack")
        file.content(h, path = CONF, data = shown, mode = "0644", _become = True)
        file.copy(h, src = "devstack/scripts/run.sh", dest = "/usr/local/sbin/devstack-stack", mode = "0755", _become = True)
        unit = file.content(h, path = "/etc/systemd/system/devstack-stack.service", mode = "0644", _become = True,
                            data = local.read(src = "devstack/templates/devstack-stack.service").out.content)
        service.service(h, name = "devstack-stack", daemon_reload = unit.changed, _become = True)
        log.info("stack.sh runs, for half an hour or so; follow it in /opt/stack/logs/stack.sh.log", host = h.name)
        cmd.ensure(h, src = "devstack/scripts/stack.sh", _name = "stack.sh", _become = True, _timeout = "2h")
        if _simulated(h, STACKED):
            return None
    _network(h)

    url = "https://%s/identity/v3" % h.address
    cmd.ensure(h, src = "devstack/scripts/project.sh", args = [url, CA, s.project, CREDENTIAL], _become = True, _timeout = "3m",
               secret_env = {"ADMIN": admin, "USER_PASSWORD": member, "CRED": credential})
    for name, i in s.images.items():
        cmd.ensure(h, src = "devstack/scripts/image.sh", args = [h.address, CA, name, i["url"], i["sha256"]],
                   secret_env = {"ADMIN": admin}, _name = "image " + name, _become = True, _timeout = "20m")

    file.fetch(h, path = CA, dest = s.dir + "/ca.crt", _become = "stack")
    out = dict(auth_url = url, region = "RegionOne", project = s.project, user = s.project,
               credential_id = file.read(h, path = CREDENTIAL).out.text.strip())
    local.write(dest = s.dir + "/connection.json", content = json.encode(out) + "\n", overwrite = True)
    return struct(**out)

def _simulated(h, path):
    """Tells whether what the course has just made is not there, as in a simulation."""
    if file.stat(h, path = path).out.exists:
        return False
    log.info("devstack: a new one: a simulation goes no further", host = h.name)
    return True

def _network(h):
    """Has the public network come back after a restart of the machine."""
    file.copy(h, src = "devstack/scripts/network.sh", dest = "/usr/local/sbin/devstack-network", mode = "0755", _become = True)
    unit = file.content(h, path = "/etc/systemd/system/devstack-network.service", mode = "0644", _become = True,
                        data = template.render(local.read(src = "devstack/templates/devstack-network.service").out.content,
                                               gateway = GATEWAY + "/" + FLOATING.split("/")[1], floating = FLOATING))
    service.service(h, name = "devstack-network", state = "started", enabled = True, daemon_reload = unit.changed, _become = True)
