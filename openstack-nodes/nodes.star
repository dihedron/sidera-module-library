"""Makes servers on OpenStack from a YAML file, and looks after them.

read() checks the text of the file, connect() signs in to the cloud it names, and
setup() makes what is missing: the SSH key, the network, the servers with their
disks and addresses, and the fleet file. It returns the hosts, ready for use.
states() and power() look after the servers, remove() deletes some by name, and
teardown() deletes everything that a file made.

Whatever it makes carries the mark of the project of the file, and it never changes
or deletes what has none. The host key of a server is read from its console, through
the API, so SSH accepts nothing else from the first connection.
"""

load("@op//cmd", "cmd")
load("@op//local", "local")
load("@op//openstack", "openstack")
load("@std//dicts.star", "merge")
load("@std//net.star", "contains", "is_ipv4", "prefix")
load("//platform/nodefile.star", "ACCOUNT", "check_account", "check_disks", "check_fields", "check_types", "fleet_text", "key_pair", "user_data", COMMON = "PATTERNS", text_of = "check_text")

REQUIRES = requires(sidera = "[0.19.0,)", plugins = {"openstack": "[0.1.0,)"})
TOOLS = tools(
    required = ["grep", "head", "sleep", "tail", "tr", "wc"],
    optional = ["blkid", "cloud-init", "mkfs.ext4", "mkfs.xfs", "mount", "restorecon", "systemctl"],
)

# What the owner of everything that the module makes begins with; the project of the
# file follows. The plugin changes and deletes nothing that lacks this mark.
OWNER = "openstack-nodes-"

# The first line of a fleet file that the module writes. A file without it belongs
# to somebody else, and setup.star does not replace it.
HEADER = "# Written by the module openstack-nodes of sidera-module-library: do not edit.\n"

# The key of a server's metadata that keeps the names of its disks, to tell later
# that one left the file.
DISKS = "openstack_nodes_disks"

# The fields of a node in the file, with their defaults. None marks one that has
# none: name, image and flavor must be given, and the others may be.
NODE = dict(ACCOUNT, **{
    "name": None,
    "image": None,
    "flavor": None,
    "disk": None,
    "address": None,
    "floating": False,
    "security_groups": [],
    "disks": [],
    "zone": None,
})

# The types of the fields of a node that are not text, but for those of ACCOUNT.
TYPES = {"floating": "bool", "security_groups": "list", "disks": "list"}

# What each text of the file must look like, and the words that say so in an error.
PATTERNS = dict(COMMON, **{
    # the mark is made of it, and has 50 characters at most
    "project": (r"[A-Za-z0-9][A-Za-z0-9._-]{0,33}$", "letters, digits, ., _ and -, at most 34"),
    "auth_url": (r"https?://[^\s?#@]+$", "the address of Keystone, such as https://keystone.example.org:5000/v3"),
    "credential_id": (r"[A-Za-z0-9-]+$", "the ID of an application credential"),
    "credential_secret": (r"[a-z][a-z0-9]*:\S+$", "a reference to a secret, such as env:OS_SECRET, and never the secret itself"),
    "ca_cert": (r"[A-Za-z0-9_.][A-Za-z0-9_./-]*$", "a file of the project"),
    "interface": (r"(public|internal)$", "public or internal"),
    "disk": (r"[1-9][0-9]*(GiB|TiB)$", "a size, such as 20GiB"),
    "object": (r"\S(.{0,253}\S)?$", "a name or an ID of OpenStack"),
})

def _text(where, field, value, pattern = None):
    """Fails unless a value is a text of the form that PATTERNS says."""
    text_of(where, field, value, patterns = PATTERNS, pattern = pattern)

def _gib(size):
    """Gives a size, such as "2TiB", as a number of GiB."""
    return int(size[:-3]) * {"GiB": 1, "TiB": 1024}[size[-3:]]

def _network(where, field, value, longest = 32):
    """Fails unless a value is an IPv4 network, such as 10.20.0.0/24."""
    if type(value) != "string" or "/" not in value or not is_ipv4(value.partition("/")[0]) or prefix(value) > longest:
        fail("%s: %s %r: want an IPv4 network, such as 10.20.0.0/24" % (where, field, value))

def read(text):
    """Checks the YAML text of a file of servers, and completes it.

    The whole text is checked before anything is made. It takes the text and not the
    name of the file, as a module from Git cannot read the files of a project.

    Args:
      text (string): the YAML, as local.read gives it.

    Returns:
      struct: what the other functions take as spec: project, cloud, network,
        ssh_from, jump, and nodes, a list of dicts with every field of NODE.

    Fails:
      When the text is not YAML, or as check() does.

    Example:
      spec = read(local.read(src = "nodes.yaml").out.content)
    """
    return check(yaml.decode(text))

def check(data):
    """Checks what a file of servers holds, and fills in the defaults.

    Use it instead of read() for data that a course has made itself. The fields are
    those of the file, which the manual lists.

    Args:
      data (dict): project, cloud, network, ssh_from, jump, defaults and nodes. All
        but network, jump and defaults must be there.

    Returns:
      struct: what the other functions take as spec, as read() returns.

    Fails:
      With a message that names the node, for an unknown field, a value of the wrong
      form, a name or an address used twice, or an address outside of the subnet.

    Example:
      spec = check({
          "project": "shop",
          "cloud": {"auth_url": "https://keystone.example.org:5000/v3", "credential_id": "2b85", "credential_secret": "env:OS_SECRET"},
          "ssh_from": ["192.0.2.0/24"],
          "network": {"name": "shop"},
          "nodes": [{"name": "web-01", "image": "debian-13", "flavor": "m1.small"}],
      })
    """
    check_fields("the file", data, ["project", "cloud", "network", "ssh_from", "jump", "defaults", "nodes"])
    project = data.get("project")
    _text("the file", "project", project)

    cloud = data.get("cloud", {})
    check_fields("cloud", cloud, ["auth_url", "credential_id", "credential_secret", "region", "interface", "ca_cert"])
    for f in ["auth_url", "credential_id", "credential_secret"]:
        _text("cloud", f, cloud.get(f))
    for f, form in [("region", "object"), ("interface", None), ("ca_cert", None)]:
        if f in cloud:
            _text("cloud", f, cloud[f], form)

    network = dict({"name": project}, **data.get("network", {}))
    check_fields("network", network, ["name", "subnet", "external", "dns"])
    _text("network", "name", network["name"], "object")
    subnet = network.get("subnet")
    if subnet != None:
        _network("network", "subnet", subnet, longest = 29)
    elif "dns" in network:
        fail("network: dns: only for a network made here, which needs subnet")
    if "external" in network:
        _text("network", "external", network["external"], "object")
    dns = network.get("dns", [])
    if type(dns) != "list" or not all([type(d) == "string" and is_ipv4(d) for d in dns]):
        fail("network: dns: want a list of IPv4 addresses")

    ssh_from = data.get("ssh_from")
    if type(ssh_from) != "list" or not ssh_from:
        # who may try to log in is never left to a default
        fail("the file: ssh_from: want the networks that SSH comes from, such as [192.0.2.0/24]")
    for n in ssh_from:
        _network("the file", "ssh_from", n)

    if "jump" in data:
        _text("the file", "jump", data["jump"], "name")

    defaults = data.get("defaults", {})
    check_fields("defaults", defaults, [f for f in NODE if f not in ("name", "address")])
    if type(data.get("nodes")) != "list" or not data["nodes"]:
        fail("the file: nodes: want a list of servers")
    out = []
    names, addresses = {}, {}
    for i, given in enumerate(data["nodes"]):
        where = "node %d" % (i + 1)
        check_fields(where, given, list(NODE))
        _text(where, "name", given.get("name"))
        # A node wins over the defaults of the file, and those over the module's. Only
        # vars are mixed; a list of a node takes the place of the other.
        n = merge(NODE, defaults, given)
        if type(n["vars"]) == "dict" and type(defaults.get("vars", {})) == "dict":
            n["vars"] = merge(defaults.get("vars", {}), n["vars"])
        out.append(_node(n, subnet, addresses, "external" in network))
        if n["name"].lower() in names:
            fail("%s: two nodes have this name" % n["name"])
        names[n["name"].lower()] = True
    return struct(project = project, cloud = cloud, network = network, ssh_from = ssh_from, jump = data.get("jump", ""), nodes = out)

def _node(n, subnet, addresses, external):
    """Checks a node that has all its fields, and completes its disks.

    Args:
      n (dict): the node, with the defaults in it.
      subnet (optional[string]): the subnet of the network, if the file has it.
      addresses (dict): the addresses taken so far, with the name of the node. This
        adds the one of n.
      external (bool): whether the file names the external network.

    Returns:
      dict: n, with a file system for each disk that is mounted.
    """
    name = n["name"]
    for f in ["image", "flavor"]:
        _text(name, f, n[f], "object")
    if n["disk"] != None:
        _text(name, "disk", n["disk"])
    if n["zone"] != None:
        _text(name, "zone", n["zone"], "object")
    check_account(name, n)
    check_types(name, n, TYPES)
    for g in n["security_groups"]:
        _text(name, "security_groups", g, "object")
    if n["floating"] and not external:
        fail("%s: floating: network needs external, the network that floating IPs come from" % name)
    a = n["address"]
    if a != None:
        if type(a) != "string" or not is_ipv4(a):
            fail("%s: address %r: want an IPv4 address" % (name, a))
        if subnet and not contains(subnet, a):
            fail("%s: address %s is not in %s" % (name, a, subnet))
        if a in addresses:
            fail("%s: address %s is also of %s" % (name, a, addresses[a]))
        addresses[a] = name
    n["disks"] = check_disks(name, n["disks"])
    for d in n["disks"]:
        # OpenStack counts in GiB
        _text("%s: disks" % name, "size", d["size"], "disk")
    return n

def connect(spec):
    """Signs in to the cloud of a file, as the owner of what the file makes.

    The first operation signs in, and not this.

    Args:
      spec (struct): what read() returned.

    Returns:
      endpoint: what the other functions take as os.

    Fails:
      When the address of the cloud is not one with TLS.

    Example:
      os = connect(spec)
    """
    c = spec.cloud
    more = {f: c[f] for f in ["region", "interface"] if f in c}
    if "ca_cert" in c:
        more["ca_cert"] = secret("file:" + c["ca_cert"])
    return openstack.connect(
        auth_url = c["auth_url"],
        credential_id = c["credential_id"],
        credential_secret = secret(c["credential_secret"]),
        owner = OWNER + spec.project,
        **more
    )

def _list(os, spec, kind):
    """Gives the objects of a kind that this file made."""
    mark = OWNER + spec.project
    return [
        o
        for o in json.decode(openstack.list(os, kind = kind).out.json)
        if "sidera:" + mark in (o.get("tags") or []) or (o.get("metadata") or {}).get("sidera_owner") == mark
    ]

def machines(os, spec, key = "", parallel = 4):
    """Makes the servers of a file, or completes those that are there.

    First come the network with its router, if the file has its subnet, and the
    security group, which lets SSH in from ssh_from and everything among the servers.
    Then each server gets its port, its disks and its floating IP. It ends when the
    host keys of all are known, and does not log in to them: ready() does.

    A second run changes nothing. A server that the file no longer has is named in a
    warning, and left as it is.

    Args:
      os (endpoint): what connect() returned.
      spec (struct): what read() returned.
      key (string): public keys, one on a line, for the nodes that have no keys of
        their own.
      parallel (int): how many servers are made at a time.

    Returns:
      list[dict]: for each server, in the order of the file, what host() takes:
        name, address, user, become, groups, vars, host_key, and jump if the file has
        it. A server that a
        simulation has not made has no host_key and no known address.

    Fails:
      Before anything changes: when a node has no key, when a disk left the file, and
      when the address of a server is another one.
      Later: when an object of the same name is not of this file, when a change takes
      a new server, or as openstack.server does. The servers made so far stay, and
      the next run goes on from there.

    Example:
      made = machines(connect(spec), spec, key = key)
    """
    if parallel < 1:
        fail("parallel: want 1 or more")
    keys = [k.strip() for k in key.splitlines() if k.strip()]
    for k in keys:
        _text("key", "key", k)
    wanted = [dict(n, keys = n["keys"] or keys) for n in spec.nodes]
    for n in wanted:
        if not n["keys"]:
            fail("%s: no public key: give key, or keys in the file" % n["name"])

    there = {o["name"]: o for o in _list(os, spec, "server")}
    for n in wanted:
        had = there.get(n["name"], {}).get("metadata", {}).get(DISKS, "")
        gone = [d for d in had.split(",") if d and d not in [x["name"] for x in n["disks"]]]
        if gone:
            # the server may be using it at this moment
            fail("%s: disks: %s left the file: unmount it and detach it by hand first, or put it back" % (n["name"], ", ".join(gone)))

    # The cloud refuses another address for a port with a floating IP, and the system
    # of a server that runs would keep the old one.
    ports = {o["name"]: [a["ip_address"] for a in o.get("fixed_ips") or []] for o in _list(os, spec, "port")}
    for n in wanted:
        had = ports.get(n["name"], [])
        if n["address"] and had and n["address"] not in had:
            fail("%s: address: it is %s, not %s: delete the server first, with down.star, or put the address back" % (n["name"], ", ".join(had), n["address"]))

    net = spec.network
    if "subnet" in net:
        openstack.network(os, name = net["name"])
        openstack.subnet(os, name = net["name"], network = net["name"], cidr = net["subnet"], dns = net.get("dns", []))
        if "external" in net:
            openstack.router(os, name = net["name"], external_network = net["external"], subnets = [net["name"]])
    openstack.security_group(
        os,
        name = spec.project,
        rules = [{"protocol": "tcp", "ports": "22", "remote": n} for n in spec.ssh_from] + [{"protocol": "any", "remote": spec.project}],
    )

    out = []
    # A few servers at a time: each group ends before the next one starts.
    for i in range(0, len(wanted), parallel):
        out += join([spawn(_machine, os, spec, n) for n in wanted[i:i + parallel]])
    names = [n["name"] for n in wanted]
    left = sorted([m for m in there if m not in names])
    if left:
        log.warn("not in the file any more, and left as they are: " + ", ".join(left))
    return out

def _machine(os, spec, n):
    """Makes one server, or completes it.

    Args:
      os (endpoint): the cloud.
      spec (struct): the file.
      n (dict): the node.

    Returns:
      dict: what host() takes.
    """
    name = n["name"]

    # A port of its own keeps the address, and takes the floating IP before the server
    # is there.
    openstack.port(
        os,
        name = name,
        network = spec.network["name"],
        addresses = [n["address"]] if n["address"] else None,
        security_groups = [spec.project] + n["security_groups"],
    )
    for d in n["disks"]:
        # The disk is a volume of its own, so it outlives the server: one made again under
        # the same name finds its data.
        openstack.volume(os, name = "%s-%s" % (name, d["name"]), size = _gib(d["size"]))
    metadata = {"sidera_user": n["user"], DISKS: ",".join([d["name"] for d in n["disks"]])}
    if n["groups"]:
        metadata["sidera_groups"] = ",".join(n["groups"])
    vm = openstack.server(
        os,
        name = name,
        image = n["image"],
        flavor = n["flavor"],
        ports = [name],
        volumes = ["%s-%s" % (name, d["name"]) for d in n["disks"]],
        root_volume = {"size": _gib(n["disk"])} if n["disk"] else None,
        zone = n["zone"],
        user_data = user_data(n),
        metadata = metadata,
        wait = "ssh_keys",
        _timeout = "20m",
    ).out
    address = vm.address
    if n["floating"]:
        address = openstack.floating_ip(os, name = name, network = spec.network["external"], port = name).out.address
    host = dict({f: n[f] for f in ["name", "user", "become", "groups", "vars"]}, address = address)
    if spec.jump:
        host["jump"] = spec.jump
    # simulate: a server that is not there yet has no key
    return dict(host, host_key = vm.host_keys) if is_known(vm.host_keys) else host

def ready(os, spec, h):
    """Waits until a server can be used, and mounts its disks.

    It logs in over SSH, waits for cloud-init to end, and formats and mounts the
    disks that have a directory. A disk that holds anything is never formatted.

    Args:
      os (endpoint): what connect() returned.
      spec (struct): what read() returned.
      h (host): the server, one of the nodes of the file.

    Fails:
      When nobody answers at its address after two minutes, when cloud-init fails, and
      when a disk holds another file system or its directory holds files.

    Example:
      parallel(hosts, lambda h: ready(os, spec, h))
    """
    n = [n for n in spec.nodes if n["name"] == h.name][0]
    retry(lambda: cmd.query(h, script = "cat /etc/hostname"), attempts = 24, delay = "5s")
    # The account and the packages are there only when cloud-init has ended.
    r = cmd.query(h, script = "cloud-init status --wait", ok_codes = [0, 1, 2], _timeout = "20m").out
    if is_known(r.exit_code) and r.exit_code == 1:  # 2: done, with warnings
        fail("%s: cloud-init failed: see /var/log/cloud-init-output.log on it" % h.name)
    for d in n["disks"]:
        if "mount" not in d:
            continue
        volume = openstack.info(os, kind = "volume", name = "%s-%s" % (h.name, d["name"])).out.id
        args = [d["name"], volume, d["mount"], d["filesystem"]]
        # The script answers 0 when the disk is mounted and 3 when there is something to do.
        r = cmd.query(h, src = "platform/scripts/disk.sh", args = ["check"] + args, ok_codes = [0, 3], _become = True).out
        if is_known(r.exit_code) and r.exit_code == 3:
            cmd.sh(h, src = "platform/scripts/disk.sh", args = ["apply"] + args, _become = True, _timeout = "30m")

def setup(there, reader, nodes, key = "", secrets = "secrets", fleet_file = "fleet.star", parallel = 4):
    """Prepares a project: the SSH key, the servers and the fleet file.

    It makes everything that is missing, and a second run changes nothing. So a
    course that installs software begins with it, and goes on with the hosts.

    A node with no keys of its own gets the public key of a pair that is made here,
    SECRETS/ssh, and its host names the private one. With key, the servers get those
    public keys instead, and the private one is where sidera looks for it, as with
    any host.

    Args:
      there (fleet): ctx.fleet. A server that is in it already is that host, as two
        hosts of a run cannot have one name.
      reader (function): gives the text of a file of the project, by its name. The
        course makes it, as in the example: local.read in this module would read the
        files of the module, when it comes from Git.
      nodes (string): the YAML file that describes the servers, in the project.
      key (string): a file of public keys, for the nodes with no keys of their own;
        empty: a pair is made.
      secrets (string): the directory of the pair. A .gitignore that keeps it out of
        Git is written there, if there is none.
      fleet_file (string): the fleet file to write; empty: none.
      parallel (int): as for machines().

    Returns:
      hostset: the hosts, in the order of the file. In a simulation, those of servers
        that are not there have no known address.

    Fails:
      Before anything is made: when the file is not right, and when the fleet file is
      there and this module did not write it. As machines() and ready(). When a server
      is in the fleet with another address than it has now: the fleet file is right by
      then, so run again.

    Example:
      reader = lambda f: local.read(src = f).out.content
      hosts = setup(ctx.fleet, reader, nodes = "nodes.yaml")
      parallel(hosts.as_user("root"), lambda h: pkg.package(h, name = "nginx"))
    """
    spec = read(reader(nodes))
    if fleet_file:
        # Looked at first: finding out after the servers are made would be late.
        old = attempt(reader, fleet_file)
        if old.ok and not old.value.startswith(HEADER):
            fail("fleet: %s is there, and this module did not write it" % fleet_file)
    own = None
    if key:
        public = reader(key)
    elif all([n["keys"] for n in spec.nodes]):
        public = ""
    else:
        pair = key_pair(secrets, spec.project)
        own, public = pair.private, pair.public
    mine = [n["name"] for n in spec.nodes if own and not n["keys"]]
    os = connect(spec)
    made = [dict(m, ssh_key = own) if m["name"] in mine else m for m in machines(os, spec, key = public, parallel = parallel)]
    # simulate: a server that is not there yet has no host key to write
    complete = all(["host_key" in m for m in made])
    if fleet_file and complete:
        # Only its owner reads it: it has the variables of the hosts.
        local.write(dest = fleet_file, content = fleet(made, project = spec.project), mode = "0600", overwrite = True)
    known = {h.name: h for h in there.all()}
    for m in made:
        h = known.get(m["name"])
        if h and is_known(m["address"]) and h.address != m["address"]:
            fail("%s: the fleet has it at %s, and it is at %s: run again, with the fleet file as it is now" % (h.name, h.address, m["address"]))
    hosts = hostset([known.get(m["name"]) or host(**m) for m in made])
    if complete:
        join([spawn(ready, os, spec, h) for h in hosts])
    return hosts

def _about(project):
    """Gives the line of a fleet file that names its project."""
    return "# The servers of the project %s.\n" % project

def fleet(made, project = ""):
    """Writes the text of a fleet file for the servers.

    Args:
      made (list[dict]): what machines() returned. A host may have ssh_key too, a
        secret(), of which the reference is written.
      project (string): the project of the file, named in the second line for unset();
        empty: no such line.

    Returns:
      string: the text, for local.write.

    Example:
      local.write(dest = "fleet/shop.star", content = fleet(made), mode = "0600", overwrite = True)
    """
    return fleet_text(made, HEADER + (_about(project) if project else ""))

def unset(spec, reader, fleet_file = "fleet.star"):
    """Empties the fleet file that setup() wrote for a project that is no more.

    The SSH key stays: it opens nothing any more, and the next setup() uses it again.

    Args:
      spec (struct): what read() returned.
      reader (function): as for setup().
      fleet_file (string): the fleet file.

    Returns:
      bool: False when the file is missing, or is not about this project; it is left
        alone then.

    Example:
      teardown(connect(spec), spec)
      unset(spec, lambda f: local.read(src = f).out.content)
    """
    old = attempt(reader, fleet_file)
    if not old.ok or not old.value.startswith(HEADER + _about(spec.project)):
        return False
    local.write(dest = fleet_file, content = HEADER, mode = "0600", overwrite = True)
    return True

def remove(os, spec, names, volumes = False):
    """Deletes servers by name, with their ports and floating IPs.

    A server is gone for good. One whose disks stay is shut down first, so that they
    have all that was written. The network stays. A name that is not there is no error,
    so a second run changes nothing.

    Args:
      os (endpoint): what connect() returned.
      spec (struct): what read() returned.
      names (list[string]): the names of the servers.
      volumes (bool): delete their disks of the field disks too, with the data.
        Otherwise they stay, and a server made again under the same name gets them
        back.

    Fails:
      When a server of that name is not of this file; it is not deleted then.

    Example:
      remove(os, spec, ["web-02"], volumes = True)
    """
    if not volumes:
        # Nova deletes a server as if its power was cut, and a system keeps what was
        # written in memory for up to half a minute.
        running = [o["name"] for o in _list(os, spec, "server") if o["status"] in ("ACTIVE", "PAUSED") and o["metadata"].get(DISKS)]
        join([spawn(power, os, spec, name, "stopped") for name in names if name in running])
    # All at once: each is deleted by itself.
    join([spawn(openstack.server, os, name = name, state = "absent", _timeout = "10m") for name in names])
    for name in names:
        openstack.floating_ip(os, name = name, state = "absent")
        openstack.port(os, name = name, state = "absent")
    if volumes:
        for v in _list(os, spec, "volume"):
            # NODE-DISK: a disk has no - in its name
            if v["name"].rpartition("-")[0] in names:
                openstack.volume(os, name = v["id"], state = "absent")

def teardown(os, spec):
    """Deletes all that a file made, with the data.

    That is every server with the mark of the project, also those that the file no
    longer has, their disks, ports and floating IPs, the security group, and the
    network with its router. A second run finds nothing to do.

    Args:
      os (endpoint): what connect() returned.
      spec (struct): what read() returned.

    Fails:
      When something that this file did not make still uses the network or the group.

    Example:
      teardown(connect(spec), spec)
    """
    remove(os, spec, [o["name"] for o in _list(os, spec, "server")], volumes = True)
    # In this order: each may be used by the ones before it. A run that was cut short
    # may have left any of them without its server.
    for kind, op in [
        ("floating_ip", openstack.floating_ip),
        ("port", openstack.port),
        ("volume", openstack.volume),
        ("router", openstack.router),
        ("security_group", openstack.security_group),
        ("network", openstack.network),
    ]:
        for o in _list(os, spec, kind):
            op(os, name = o["id"], state = "absent")

def states(os, spec):
    """Tells how each server of a file is.

    It changes nothing.

    Args:
      os (endpoint): what connect() returned.
      spec (struct): what read() returned.

    Returns:
      map[string, string]: for each server by name, its state as Nova writes it, such
        as "ACTIVE" or "SHUTOFF".

    Example:
      log.info(str(states(os, spec)))
    """
    return {o["name"]: o["status"] for o in _list(os, spec, "server")}

def power(os, spec, name, state):
    """Starts a server, stops it, or puts it aside.

    "stopped" shuts it down: Nova asks its system, and cuts the power if it is not down
    in a minute. "off" cuts the power, as when a server fails. Nova does that with a
    hard reboot, and stops the server while it starts again, so its services may run for
    up to a minute. "paused" freezes it in the memory of its host. "shelved" shuts it
    down, stores its root disk as an image and frees its host. "running" brings it back
    from any of them.

    Args:
      os (endpoint): what connect() returned.
      spec (struct): what read() returned.
      name (string): the server.
      state (enum{running,stopped,off,paused,shelved}): what it becomes.

    Returns:
      bool: True if it changed.

    Fails:
      When the file has made no server with that name. When one that is down or shelved
      is to be paused.

    Example:
      power(os, spec, "web-01", "stopped")
      power(os, spec, "web-01", "running")
    """
    if state not in ("running", "stopped", "off", "paused", "shelved"):
        fail("%s: state %r: want running, stopped, off, paused or shelved" % (name, state))
    there = states(os, spec)
    if name not in there:
        fail("%s: no server of the project %s: it has %s" % (name, spec.project, ", ".join(sorted(there)) or "none"))
    # Nothing but the state is given, so nothing else of the server changes.
    return openstack.server(os, name = name, state = state, _timeout = "30m").changed
