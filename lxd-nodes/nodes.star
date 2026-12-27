"""Makes virtual machines on LXD from a YAML file, and looks after them.

read() checks the text of the file, connect() opens the LXD project it names,
and nodes() makes the machines, or completes them, and returns their hosts.
setup() does all of this for a project that has nothing yet: it makes the SSH key
too, and writes the fleet file; unset() empties that file after teardown().
states() and power() look after the machines, remove() deletes some by name, and
teardown() deletes everything that a file made but its pool.

All of it goes through LXD: the module opens no SSH connection, and what it does
inside a machine goes through LXD's agent. Whatever it makes carries a mark, and
it never changes or deletes what has none.
"""

load("@op//local", "local")
load("@op//lxd", "lxd")
load("@std//dicts.star", "merge")
load("@std//net.star", "contains", "is_ipv4", "prefix", net_host = "host")

REQUIRES = requires(sidera = "[0.18.0,)", plugins = {"lxd": "[0.6.0,)"})

# The mark of everything the module makes, a key of LXD's configuration: nothing
# else is changed or deleted.
OWNER = "user.sidera-lxd-nodes"

# The key of LXD's configuration that keeps what a machine was made from, to tell
# later what cannot change in place.
SEED = "user.sidera-lxd-nodes-seed"

# The first line of a fleet file that the module writes. A file without it belongs
# to somebody else, and setup.star does not replace it.
HEADER = "# Written by the module lxd-nodes of sidera-module-library: do not edit.\n"

# The fields of a node in the file, with their defaults. None marks one that has
# none: name and image must be given, and an address and a time zone may be.
NODE = {
    "name": None,
    "image": None,
    "cpus": 1,
    "memory": "1GiB",
    "disk": "10GiB",
    "address": None,
    "disks": [],
    "networks": [],
    "user": "deploy",
    "become": "sudo",
    "keys": [],
    "groups": [],
    "vars": {},
    "packages": [],
    "timezone": None,
    "cloud_init": {},
    "autostart": True,
    "secureboot": False,
}

# The types of the fields of a node that are not text.
TYPES = {
    "cpus": "int",
    "disks": "list",
    "networks": "list",
    "keys": "list",
    "groups": "list",
    "packages": "list",
    "vars": "dict",
    "cloud_init": "dict",
    "autostart": "bool",
    "secureboot": "bool",
}

# What each text of the file must look like, and the words that say so in an
# error. The names go into LXD's API and into scripts, so nothing else passes.
PATTERNS = {
    "name": (r"[A-Za-z]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?$", "letters, digits and -, at most 63, as a host name"),
    "image": (r"[A-Za-z0-9][A-Za-z0-9._/:-]*$", "an image, such as ubuntu:24.04"),
    "memory": (r"[1-9][0-9]*(MiB|GiB|TiB)$", "a size, such as 2GiB"),
    "disk": (r"[1-9][0-9]*(MiB|GiB|TiB)$", "a size, such as 20GiB"),
    "size": (r"[1-9][0-9]*(MiB|GiB|TiB)$", "a size, such as 100GiB"),
    "user": (r"[a-z_][a-z0-9_-]{0,31}$", "a login name"),
    "become": (r"(sudo|doas)$", "sudo or doas"),
    "timezone": (r"[A-Za-z0-9_+-]+(/[A-Za-z0-9_+-]+)*$", "a time zone, such as Europe/Rome"),
    "mount": (r"(/[A-Za-z0-9_-][A-Za-z0-9._-]*)+$", "an absolute path"),
    "filesystem": (r"(ext4|xfs)$", "ext4 or xfs"),
    # no -: the volume of a disk is named NODE-DISK, and its serial number is cut at 20
    "disks.name": (r"[a-z][a-z0-9]{0,15}$", "lower-case letters and digits, at most 16"),
    "object": (r"[A-Za-z0-9][A-Za-z0-9._-]*$", "a name of LXD"),
    "group": (r"[A-Za-z_][A-Za-z0-9_.-]*$", "a name of a group"),
    "package": (r"[A-Za-z0-9][A-Za-z0-9.+_:~=*-]*$", "a name of a package"),
    "key": (r"(ssh-|ecdsa-|sk-)[A-Za-z0-9@.-]+ [A-Za-z0-9+/=]+( [^\n]*)?$", "an OpenSSH public key"),
}

def _text(where, field, value, pattern = None):
    """Fails unless a value is a text of the right form.

    Args:
      where (string): what the error begins with, such as the name of the node.
      field (string): the field, a key of PATTERNS.
      value (any): the value given.
      pattern (optional[string]): the key of PATTERNS, if it is not field.
    """
    want, meaning = PATTERNS[pattern or field]
    if type(value) != "string" or not re.match(want, value):
        # not the value: it may be a private key
        fail("%s: %s%s: want %s" % (where, field, "" if field in ("key", "keys") else " %r" % (value,), meaning))

def _fields(where, given, known):
    """Fails unless given is a dict with known keys only.

    Args:
      where (string): what the error begins with.
      given (any): the value given.
      known (list[string]): the keys it may have.
    """
    if type(given) != "dict":
        fail("%s: want fields, not %r" % (where, given))
    for f in given:
        if f not in known:
            fail("%s: unknown field %r: want %s" % (where, f, ", ".join(known)))

def _mib(size):
    """Gives a size, such as "2GiB", in MiB, so that two sizes compare."""
    return int(size[:-3]) * {"MiB": 1, "GiB": 1024, "TiB": 1024 * 1024}[size[-3:]]

def read(text):
    """Checks the YAML text of a file of machines, and completes it.

    The whole text is checked before anything is made. It takes the text and not the
    name of the file, as a module from Git cannot read the files of a project.

    Args:
      text (string): the YAML, as local.read gives it.

    Returns:
      struct: what the other functions take as spec: project, pool, network, and
        nodes, a list of dicts with every field of NODE.

    Fails:
      When the text is not YAML, or as check() does.

    Example:
      spec = read(local.read(src = "nodes.yaml").out.content)
    """
    return check(yaml.decode(text))

def check(data):
    """Checks what a file of machines holds, and fills in the defaults.

    Use it instead of read() for data that a course has made itself. The fields are
    those of the file, which the manual lists.

    Args:
      data (dict): project, pool, network, defaults and nodes. Only nodes must be
        there.

    Returns:
      struct: what the other functions take as spec, as read() returns.

    Fails:
      With a message that names the node, for an unknown field, a value of the wrong
      form, a name or an address used twice, or an address outside of its network.

    Example:
      spec = check({
          "project": "shop",
          "defaults": {"image": "ubuntu:24.04"},
          "nodes": [{"name": "web-01"}, {"name": "web-02"}],
      })
    """
    _fields("the file", data, ["project", "pool", "network", "defaults", "nodes"])
    project = data.get("project", "default")
    _text("the file", "project", project, "object")

    pool = data.get("pool", {"name": "default"})
    _fields("pool", pool, ["name", "driver", "size"])
    _text("pool", "name", pool.get("name"), "object")
    if "driver" in pool:
        _text("pool", "driver", pool["driver"], "object")
    if "size" in pool:
        _text("pool", "size", pool["size"])
        if "driver" not in pool:
            fail("pool: size: only for a pool made here, which needs driver")

    network = data.get("network", {"name": "lxdbr0"})
    _fields("network", network, ["name", "subnet"])
    _text("network", "name", network.get("name"), "object")
    subnet = network.get("subnet")
    if subnet != None:
        if type(subnet) != "string" or not is_ipv4(subnet.partition("/")[0]) or prefix(subnet) < 8 or prefix(subnet) > 29:
            fail("network: subnet %r: want an IPv4 network from /8 to /29, such as 10.20.0.0/24" % (subnet,))

    defaults = data.get("defaults", {})
    _fields("defaults", defaults, [f for f in NODE if f not in ("name", "address")])
    if type(data.get("nodes")) != "list" or not data["nodes"]:
        fail("the file: nodes: want a list of machines")
    out = []
    names, addresses = {}, {}
    for i, given in enumerate(data["nodes"]):
        where = "node %d" % (i + 1)
        _fields(where, given, list(NODE))
        _text(where, "name", given.get("name"))
        # A node wins over the defaults of the file, and those over the module's. Only
        # vars are mixed; a list of a node takes the place of the other.
        n = merge(NODE, defaults, given)
        if type(n["vars"]) == "dict" and type(defaults.get("vars", {})) == "dict":
            n["vars"] = merge(defaults.get("vars", {}), n["vars"])
        out.append(_node(n, subnet, addresses, network["name"]))
        if n["name"].lower() in names:
            fail("%s: two nodes have this name" % n["name"])
        names[n["name"].lower()] = True
    return struct(project = project, pool = pool, network = network, nodes = out)

def _node(n, subnet, addresses, network):
    """Checks a node that has all its fields, and completes its disks.

    Args:
      n (dict): the node, with the defaults in it.
      subnet (optional[string]): the subnet of the network, if the file has it.
      addresses (dict): the addresses taken so far, by network and address, with the
        name of the node. This adds those of n.
      network (string): the name of the network of the file.

    Returns:
      dict: n, with a file system for each disk that is mounted.
    """
    name = n["name"]
    for f in ["image", "memory", "disk", "user", "become"]:
        _text(name, f, n[f])
    if n["timezone"] != None:
        _text(name, "timezone", n["timezone"])
    for f, t in TYPES.items():
        if type(n[f]) != t:
            fail("%s: %s: want %s, not %r" % (name, f, {"int": "a number", "list": "a list", "dict": "fields", "bool": "true or false"}[t], n[f]))
    if n["cpus"] < 1:
        fail("%s: cpus: want 1 or more" % name)
    if n["image"].startswith("images:") and "cloud" not in n["image"].split("/"):
        fail("%s: image %s: want its /cloud variant, which has cloud-init" % (name, n["image"]))
    if n["user"] == "root":
        fail("%s: user: want an account of its own, not root" % name)
    for k in n["keys"]:
        _text(name, "keys", k, "key")
    for g in n["groups"]:
        _text(name, "groups", g, "group")
    for p in n["packages"]:
        _text(name, "packages", p, "package")

    # Two machines at one address would answer in turn, and look like a fault of the
    # network.
    def take(net, address):
        if type(address) != "string" or not is_ipv4(address):
            fail("%s: address %r: want an IPv4 address" % (name, address))
        if (net, address) in addresses:
            fail("%s: address %s is also of %s" % (name, address, addresses[(net, address)]))
        addresses[(net, address)] = name

    if n["address"] != None:
        take(network, n["address"])
        if subnet:
            _inside(name, n["address"], subnet)

    # Copies: the disks may come from the defaults, which the nodes share.
    n["disks"] = [dict(d) if type(d) == "dict" else d for d in n["disks"]]
    seen = {}
    for d in n["disks"]:
        where = "%s: disks" % name
        _fields(where, d, ["name", "size", "mount", "filesystem"])
        _text(where, "name", d.get("name"), "disks.name")
        _text(where, "size", d.get("size"))
        if d["name"] in ("root", "eth0"):
            fail("%s: %s is a name of the machine's own" % (where, d["name"]))
        if "mount" in d:
            _text(where, "mount", d["mount"])
            d["filesystem"] = d.get("filesystem", "ext4")
            _text(where, "filesystem", d["filesystem"])
        elif "filesystem" in d:
            fail("%s: %s: filesystem without mount" % (where, d["name"]))
        for key in [d["name"]] + ([d["mount"]] if "mount" in d else []):
            if key in seen:
                fail("%s: %s is there twice" % (where, key))
            seen[key] = True

    # The network of the file is eth0 already.
    seen = {network: True}
    for w in n["networks"]:
        where = "%s: networks" % name
        _fields(where, w, ["name", "address"])
        _text(where, "name", w.get("name"), "object")
        if w["name"] in seen:
            fail("%s: %s is there twice" % (where, w["name"]))
        seen[w["name"]] = True
        take(w["name"], w.get("address"))
    return n

def _inside(name, address, net):
    """Fails unless a machine can have an address of a network.

    Args:
      name (string): the node, for the error.
      address (string): the address.
      net (string): the network, or an address in it with its prefix.
    """
    if not contains(net, address):
        fail("%s: address %s is not in %s" % (name, address, net))
    if address in (net_host(net, 0), net_host(net, 1), net_host(net, -1)):
        fail("%s: address %s is the network's own, LXD's or the broadcast address of %s" % (name, address, net))

def connect(spec, **lxd_args):
    """Opens the LXD of a file, and its project.

    Nothing is made. The project may be missing: nodes() makes it.

    Args:
      spec (struct): what read() returned; only its project counts here.
      **lxd_args (any): how to reach an LXD that is not on this machine, as for
        lxd.connect: url, client_cert, client_key and server_cert.

    Returns:
      struct: what the other functions take as lx: project, server for what is
        outside of the project, and machines for what is in it.

    Fails:
      When LXD does not answer.

    Example:
      lx = connect(spec)
    """
    return struct(
        project = spec.project,
        server = lxd.connect(owner = OWNER, **lxd_args),
        machines = lxd.connect(project = spec.project, owner = OWNER, **lxd_args),  # fails until the project is there
    )

def _query(lx, path):
    """Reads an object of LXD's API; None if it is not there."""
    # Reads only, so it runs in a simulation too.
    r = lxd.query(lx, path = path).out
    return json.decode(r.json) if r.exists else None

def _instances(lx):
    """Gives the instances of the project by name; None without the project."""
    if _query(lx.server, "/1.0/projects/" + lx.project) == None:
        return None
    return {i["name"]: i for i in _query(lx.machines, "/1.0/instances?recursion=1") or []}

def nodes(lx, spec, **options):
    """Makes the machines of a file, or completes them, and returns their hosts.

    It does what machines() does, for a course that goes on to work on the machines
    in the same run.

    Args:
      lx (struct): what connect() returned.
      spec (struct): what read() returned.
      **options (any): key, restart and parallel, as for machines().

    Returns:
      hostset: the hosts, in the order of the file, with the groups and the
        variables that it gives them. They accept SSH already.

    Fails:
      As machines().

    Example:
      hosts = nodes(connect(spec), spec, key = key)
      web = hosts.filter(lambda h: "web" in h.groups)
    """
    return hostset([host(**m) for m in machines(lx, spec, **options)])

def machines(lx, spec, key = "", restart = False, parallel = 2):
    """Makes the machines of a file, or completes those that are there.

    First it looks at everything, and refuses what cannot be done before anything
    changes. Then it makes the pool and the network, if the file describes them, the
    project and the machines, and waits for each until cloud-init has ended, its
    disks are mounted and sshd listens.

    A second run changes nothing. A machine that the file no longer has is named in
    a warning, and left as it is. A change that needs a restart is left out with a
    warning, unless restart is set.

    Args:
      lx (struct): what connect() returned.
      spec (struct): what read() returned.
      key (string): public keys, one on a line, for the nodes that have no keys of
        their own.
      restart (bool): stop and start the machines whose changes need it.
      parallel (int): how many machines are made at a time. LXD gives up on an image
        after five minutes, so raise it on fast storage only.

    Returns:
      list[dict]: for each machine, in the order of the file, what host() takes:
        name, address, user, become, groups, vars and host_key. A machine that a
        simulation has not made has no host_key, and maybe no known address.

    Fails:
      Before anything changes: when a node has no key, when a pool, a network or an
      instance is not as the file needs it, and when a change takes a new machine.
      Later: when cloud-init fails, or a disk cannot be mounted; the machines made
      so far stay, and the next run goes on from there.

    Example:
      made = machines(connect(spec), spec, key = key, restart = True)
      local.write(dest = "fleet/shop.star", content = fleet(made), overwrite = True)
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

    # everything is looked at before anything is made
    there = _instances(lx)
    prefixes = {}
    for n in wanted:
        for w in n["networks"]:
            if w["name"] not in prefixes:
                net = _query(lx.server, "/1.0/networks/" + w["name"])
                gateway = (net or {}).get("config", {}).get("ipv4.address", "none")
                if "/" not in gateway:
                    fail("%s: networks: LXD has no network %s with IPv4 addresses" % (n["name"], w["name"]))
                prefixes[w["name"]] = gateway
            _inside(n["name"], w["address"], prefixes[w["name"]])
    for what, path in [("pool", "/1.0/storage-pools/"), ("network", "/1.0/networks/")]:
        o = getattr(spec, what)
        if not ("driver" in o or "subnet" in o) and _query(lx.server, path + o["name"]) == None:
            fail("%s: LXD has no %s" % (what, o["name"]))
    for n in wanted:
        if n["name"] in (there or {}):
            _changeable(lx.machines, spec, n, there[n["name"]])

    # Only a pool with a driver and a network with a subnet are the file's to make;
    # the others were there before, and are used as they are. The pool stays for ever:
    # no function of this module deletes it.
    if "driver" in spec.pool:
        size = {"size": spec.pool["size"]} if "size" in spec.pool else {}
        lxd.storage_pool(lx.server, name = spec.pool["name"], driver = spec.pool["driver"], config = size)
    if "subnet" in spec.network:
        subnet = spec.network["subnet"]
        # A bridge of its own, with NAT and DHCP. LXD takes the first address.
        lxd.network(lx.server, name = spec.network["name"], config = {
            "ipv4.address": "%s/%d" % (net_host(subnet, 1), prefix(subnet)),
            "ipv4.nat": "true",
            "ipv6.address": "none",
        })

    if there == None:
        # The project has its own profiles, so that those of others do not get into the
        # machines, and shares the images, so that each is downloaded once.
        project = lxd.project(lx.server, name = spec.project, features = {"images": False, "profiles": True}).out
        if not is_known(project.json):
            # simulate: LXD answers nothing about a project that is not there
            log.info("in the new project %s, the machines %s" % (spec.project, ", ".join([n["name"] for n in wanted])))
            return [dict(_host(n), address = n["address"] or project.json) for n in wanted]

    out = []
    # A few machines at a time: each group ends before the next one starts.
    for i in range(0, len(wanted), parallel):
        out += join([spawn(_machine, lx.machines, spec, n, (there or {}).get(n["name"]), prefixes, restart) for n in wanted[i:i + parallel]])
    names = [n["name"] for n in wanted]
    left = sorted([m for m, i in (there or {}).items() if m not in names and i["config"].get(OWNER) == "yes"])
    if left:
        log.warn("not in the file any more, and left as they are: " + ", ".join(left))
    return out

def _host(n):
    """Gives what the file itself knows of a host, for host()."""
    return {f: n[f] for f in ["name", "user", "become", "groups", "vars"]}

def _seed(n):
    """Gives what cloud-init used when it made the machine, and never reads again."""
    return {f: n[f] for f in ["image", "user", "become", "keys", "packages", "timezone", "cloud_init"]}

def _changeable(lx, spec, n, have):
    """Refuses what only a new machine can have, before anything changes.

    Args:
      lx (endpoint): the project.
      spec (struct): the file.
      n (dict): the node.
      have (dict): its instance, as LXD has it.
    """
    name = n["name"]
    if have["config"].get(OWNER) != "yes":
        fail("%s: LXD has an instance of this name that this module did not make" % name)
    seed = json.decode(have["config"].get(SEED, "{}"))
    changed = [f for f, v in _seed(n).items() if seed.get(f) != v]
    root = have["devices"].get("root", {})
    if root.get("pool") != spec.pool["name"]:
        changed.append("pool")
    if _mib(n["disk"]) < _mib(root.get("size", n["disk"])):
        changed.append("disk, which cannot shrink")
    disks = {d["name"]: d for d in n["disks"]}
    nets = {w["name"]: w for w in n["networks"]}
    for dev, d in have["devices"].items():
        if dev not in ("root", "eth0") and d["type"] == "disk":
            if dev not in disks:
                changed.append("disks, without " + dev)
                continue
            vol = _query(lx, "/1.0/storage-pools/%s/volumes/custom/%s" % (d["pool"], d["source"]))
            if vol and _mib(vol["config"]["size"]) != _mib(disks[dev]["size"]):
                changed.append("the size of disk " + dev)
        elif dev != "eth0" and d["type"] == "nic" and d["network"] not in nets:
            changed.append("networks, without " + d["network"])
    if changed:
        fail("%s: only a new machine can have another %s: put it back, or delete the machine first" % (name, "; ".join(changed)))

def _machine(lx, spec, n, have, prefixes, restart):
    """Makes one machine, or completes it, and waits until it is ready.

    Args:
      lx (endpoint): the project.
      spec (struct): the file.
      n (dict): the node.
      have (optional[dict]): its instance, as LXD has it; None if there is none.
      prefixes (map[string, string]): for each other network, its gateway with the
        prefix.
      restart (bool): whether the machine may be restarted.

    Returns:
      dict: what host() takes.
    """
    name = n["name"]
    config = {
        "limits.cpu": str(n["cpus"]),
        "limits.memory": n["memory"],
        "security.secureboot": "true" if n["secureboot"] else "false",
    }
    nic = {"type": "nic", "network": spec.network["name"], "name": "eth0"}
    if n["address"]:
        nic["ipv4.address"] = n["address"]
    devices = {"root": {"type": "disk", "path": "/", "pool": spec.pool["name"], "size": n["disk"]}, "eth0": nic}
    # a network keeps its place: the machine knows its interface by it
    places = {d["network"]: dev for dev, d in (have or {}).get("devices", {}).items() if d["type"] == "nic"}
    for w in n["networks"]:
        dev = places.setdefault(w["name"], "eth%d" % max(1, len(places)) if have else "eth%d" % (len(places) + 1))
        devices[dev] = {"type": "nic", "network": w["name"], "name": dev, "ipv4.address": w["address"]}

    stop = False
    if have:
        # None of these is changed on a machine that runs.
        waits = [k for k, v in config.items() if have["config"].get(k) != v] + [d for d, v in devices.items() if have["devices"].get(d) != v]
        if waits and have["status"] == "Running":
            if restart:
                stop = True
            else:
                log.warn("%s: not changed, as it needs a restart (restart = true): %s" % (name, ", ".join(waits)))
                config = {k: v for k, v in config.items() if k not in waits}
                devices = {d: v for d, v in devices.items() if d not in waits}
    else:
        config.update({
            SEED: json.encode(_seed(n)),
            "cloud-init.user-data": _user_data(n),
        })
    config["boot.autostart"] = "true" if n["autostart"] else "false"
    for d in n["disks"]:
        # The disk is a volume of its own, so it outlives the machine: a machine made
        # again under the same name finds its data. A disk is attached without a restart.
        lxd.storage_volume(lx, pool = spec.pool["name"], name = "%s-%s" % (name, d["name"]), content_type = "block", size = d["size"])
        devices[d["name"]] = {"type": "disk", "pool": spec.pool["name"], "source": "%s-%s" % (name, d["name"])}

    # Every step names the machine with what it changes only: LXD keeps the rest.
    def keep(state, config = {}, devices = {}, wait_agent = False):
        return lxd.instance(lx, name = name, type = "virtual-machine", image = n["image"], profiles = [], state = state,
                            config = config, devices = devices, wait_agent = wait_agent, _timeout = "30m").out

    if n["networks"] and (not have or stop):
        # LXD gives the interfaces their MAC addresses, which cloud-init must know before the start
        if stop:
            keep("stopped")
        # Made, or changed, and not started yet.
        made = keep("stopped", config, devices)
        if is_known(made.json):
            config["cloud-init.network-config"] = _network_config(n, json.decode(made.json), prefixes)
    elif stop:
        keep("stopped")
    # From here on the machine runs, and LXD's agent in it answers.
    vm = keep("running", config, devices, wait_agent = True)
    if not is_known(vm.json):
        # simulate: there is no machine to ask yet
        return dict(_host(n), address = n["address"] or vm.ipv4)
    _ready(lx, spec, n)
    return dict(
        _host(n),
        address = _address(lx, name, json.decode(vm.json)),
        host_key = _inside_run(lx, name, ["cat", "/etc/ssh/ssh_host_ed25519_key.pub"]).strip(),
    )

def _user_data(n):
    """Writes the text that cloud-init reads at the first start.

    It has the account with its keys, the packages and the script that lets the
    account become root; cloud_init of the node comes last.
    """
    data = {
        "ssh_pwauth": False,
        "package_update": True,
        "packages": [n["become"], "openssh-server", "e2fsprogs", "xfsprogs"] + n["packages"],
        "users": [{
            "name": n["user"],
            "shell": "/bin/sh",
            # "*" is no password, but no locked account either, which some sshd refuse
            "lock_passwd": False,
            "passwd": "*",
            "ssh_authorized_keys": n["keys"],
        }],
        "runcmd": [["sh", "-c", template.render(src = "lxd-nodes/scripts/access.sh"), "access.sh", n["user"], n["become"]]],
    }
    if n["timezone"]:
        data["timezone"] = n["timezone"]
    for k, v in n["cloud_init"].items():
        data[k] = data[k] + v if type(data.get(k)) == "list" and type(v) == "list" else v
    return "#cloud-config\n" + yaml.encode(data)

def _network_config(n, instance, prefixes):
    """Writes the network of a machine with more than one interface, for cloud-init.

    eth0 asks DHCP, and the others have the addresses of the file and no route, so
    that the default route is always the one of eth0.

    Args:
      n (dict): the node.
      instance (dict): its instance, which has the MAC addresses.
      prefixes (map[string, string]): for each other network, its gateway with the
        prefix.

    Returns:
      string: the YAML.
    """
    addresses = {w["name"]: "%s/%d" % (w["address"], prefix(prefixes[w["name"]])) for w in n["networks"]}
    out = []
    for dev, d in sorted(instance["devices"].items()):
        if d["type"] == "nic":
            subnet = {"type": "dhcp"} if dev == "eth0" else {"type": "static", "address": addresses[d["network"]]}
            out.append({"type": "physical", "name": dev, "mac_address": instance["config"]["volatile.%s.hwaddr" % dev], "subnets": [subnet]})
    return yaml.encode({"version": 1, "config": out})

def _inside_run(lx, name, argv):
    """Runs a command that only reads in a machine, and gives its output."""
    r = lxd.exec_query(lx, instance = name, argv = argv, _timeout = "5m").out
    if r.rc != 0:
        fail("%s: %s: %s" % (name, " ".join(argv[-1:]), r.stderr.strip()))
    return r.stdout

def _ready(lx, spec, n):
    """Waits for cloud-init, mounts the disks, and waits for sshd.

    Args:
      lx (endpoint): the project.
      spec (struct): the file, for its project in a message.
      n (dict): the node.
    """
    name = n["name"]
    # The account and the packages are there only when cloud-init has ended.
    r = lxd.exec_query(lx, instance = name, argv = ["cloud-init", "status", "--wait"], _timeout = "20m").out
    if r.rc not in (0, 2):  # 2: done, with warnings
        fail("%s: cloud-init did not finish: lxc --project %s exec %s -- cat /var/log/cloud-init-output.log" % (name, spec.project, name))
    disk = template.render(src = "lxd-nodes/scripts/disk.sh")
    for d in n["disks"]:
        if "mount" not in d:
            continue
        argv = lambda what: ["sh", "-c", disk, "disk.sh", what, d["name"], d["mount"], d["filesystem"]]
        # The script answers 0 when the disk is mounted and 3 when there is something to
        # do. It never formats a disk that holds anything.
        r = lxd.exec_query(lx, instance = name, argv = argv("check"), _timeout = "2m").out
        if r.rc == 3:
            r = lxd.exec(lx, instance = name, argv = argv("apply"), _timeout = "30m").out
        if r.rc != 0:
            fail("%s: %s" % (name, r.stderr.strip()))
    # Asked inside the machine: the controller may have no route to it.
    r = lxd.exec_query(lx, instance = name, argv = ["sh", "-c", template.render(src = "lxd-nodes/scripts/listening.sh")], _timeout = "2m").out
    if r.rc != 0:
        fail("%s: %s" % (name, r.stderr.strip()))

def _address(lx, name, instance):
    """Finds the IPv4 address of eth0.

    It is the one of the file, or the one that DHCP gave, which LXD reads in the
    machine.

    Args:
      lx (endpoint): the project.
      name (string): the machine.
      instance (dict): its instance, as LXD has it.

    Returns:
      string: the address.
    """
    fixed = instance["devices"]["eth0"].get("ipv4.address")
    if fixed:
        return fixed
    mac = instance["config"]["volatile.eth0.hwaddr"]
    state = _query(lx, "/1.0/instances/%s/state" % name)
    for i in ((state or {}).get("network") or {}).values():
        if i["hwaddr"] == mac:
            for a in i["addresses"]:
                if a["family"] == "inet" and a["scope"] == "global":
                    return a["address"]
    fail("%s: DHCP gave no IPv4 address" % name)

def setup(there, reader, nodes, key = "", secrets = "secrets", fleet_file = "fleet.star", restart = False, parallel = 2):
    """Prepares a project: the SSH key, the machines and the fleet file.

    It makes everything that is missing, and a second run changes nothing. So a
    course that installs software begins with it, and goes on with the hosts.

    A node with no keys of its own gets the public key of a pair that is made here,
    SECRETS/ssh, and its host names the private one. With key, the machines get those
    public keys instead, and the private one is where sidera looks for it, as with
    any host.

    Args:
      there (fleet): ctx.fleet. A machine that is in it already is that host, as two
        hosts of a run cannot have one name.
      reader (function): gives the text of a file of the project, by its name. The
        course makes it, as in the example: local.read in this module would read the
        files of the module, when it comes from Git.
      nodes (string): the YAML file that describes the machines, in the project.
      key (string): a file of public keys, for the nodes with no keys of their own;
        empty: a pair is made.
      secrets (string): the directory of the pair. A .gitignore that keeps it out of
        Git is written there, if there is none.
      fleet_file (string): the fleet file to write; empty: none.
      restart (bool): as for machines().
      parallel (int): as for machines().

    Returns:
      hostset: the hosts, in the order of the file. In a simulation, those of
        machines that are not there have no known address.

    Fails:
      Before anything is made: when the file is not right, and when the fleet file is
      there and this module did not write it. As machines(). When a machine is in the
      fleet with another address than it has now: the fleet file is right by then, so
      run again.

    Example:
      reader = lambda f: local.read(src = f).out.content
      hosts = setup(ctx.fleet, reader, nodes = "nodes.yaml")
      parallel(hosts.as_user("root"), lambda h: pkg.package(h, name = "nginx"))
    """
    spec = read(reader(nodes))
    if fleet_file:
        # Looked at first: finding out after the machines are made would be late.
        old = attempt(reader, fleet_file)
        if old.ok and not old.value.startswith(HEADER):
            fail("fleet: %s is there, and this module did not write it" % fleet_file)
    own = None
    if key:
        public = reader(key)
    elif all([n["keys"] for n in spec.nodes]):
        public = ""
    else:
        # one that is there and differs is somebody's, and stays
        attempt(local.write, dest = secrets + "/.gitignore", content = "*\n")
        own = secret("file:%s/ssh" % secrets)
        public = local.ssh_key(dest = secrets + "/ssh", comment = spec.project).out.public_key
        if not is_known(public):
            # simulate: no machine that is there can have a key that is not made yet
            public = "ssh-ed25519 AAAA made-by-the-run"
    mine = [n["name"] for n in spec.nodes if own and not n["keys"]]
    made = [
        dict(m, ssh_key = own) if m["name"] in mine else m
        for m in machines(connect(spec), spec, key = public, restart = restart, parallel = parallel)
    ]
    # simulate: a machine that is not there yet has no host key to write
    if fleet_file and all(["host_key" in m for m in made]):
        # Only its owner reads it: it has the variables of the hosts.
        local.write(dest = fleet_file, content = fleet(made, project = spec.project), mode = "0600", overwrite = True)
    known = {h.name: h for h in there.all()}
    for m in made:
        h = known.get(m["name"])
        if h and is_known(m["address"]) and h.address != m["address"]:
            fail("%s: the fleet has it at %s, and it is at %s: run again, with the fleet file as it is now" % (h.name, h.address, m["address"]))
    return hostset([known.get(m["name"]) or host(**m) for m in made])

def unset(spec, reader, fleet_file = "fleet.star"):
    """Empties the fleet file that setup() wrote for a project that is no more.

    The hosts in it are deleted, and a later run must not look for them. The SSH key
    stays: it opens nothing any more, and the next setup() uses it again.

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

def _about(project):
    """Gives the line of a fleet file that names its LXD project."""
    return "# The machines of the LXD project %s.\n" % project

def fleet(made, project = ""):
    """Writes the text of a fleet file for the machines.

    It has a line for each group and one for each host, with its key, so that the
    courses that come later need nothing else. It holds the variables too: keep
    secrets out of them.

    Args:
      made (list[dict]): what machines() returned. A host may have ssh_key too, a
        secret(), of which the reference is written.
      project (string): the LXD project, named in the second line for unset(); empty:
        no such line.

    Returns:
      string: the text, for local.write.

    Example:
      local.write(dest = "fleet/shop.star", content = fleet(made), mode = "0600", overwrite = True)
    """
    out = [HEADER + (_about(project) if project else "")]
    for g in sorted({g: True for m in made for g in m["groups"]}):
        out.append("group(%r)" % g)
    for m in made:
        rest = ", ".join(["%s = %r" % (k, m[k]) for k in ["address", "user", "become", "groups", "vars", "host_key"]])
        if "ssh_key" in m:
            rest += ", ssh_key = secret(%r)" % m["ssh_key"].ref
        out.append("host(%r, %s)" % (m["name"], rest))
    return "\n".join(out) + "\n"

def remove(lx, names, volumes = False):
    """Deletes machines by name.

    A machine is stopped as if its power was cut, and is gone for good. The project,
    the network and the pool stay. A name that is not there is no error, so a second
    run changes nothing.

    Args:
      lx (struct): what connect() returned.
      names (list[string]): the names of the machines.
      volumes (bool): delete their disks of the field disks too, with the data.
        Otherwise they stay, and a machine made again under the same name gets them
        back.

    Fails:
      When the project is not there, or this module did not make one of the
      machines; nothing is deleted then.

    Example:
      remove(connect(spec), ["web-02"], volumes = True)
    """
    there = _instances(lx)
    if there == None:
        fail("LXD has no project %s" % lx.project)
    for name in names:
        if name in there and there[name]["config"].get(OWNER) != "yes":
            fail("%s: this module did not make it" % name)
    # All at once: each is deleted by itself.
    join([spawn(lxd.instance, lx.machines, name = name, type = "virtual-machine", state = "absent") for name in names])
    if volumes:
        # NODE-DISK: a disk has no - in its name
        _drop_volumes(lx, lambda v: v.rpartition("-")[0] in names)

def _drop_volumes(lx, wanted):
    """Deletes the disks of this module whose names a function accepts.

    Args:
      lx (struct): what connect() returned.
      wanted (function): takes the name of a volume, and returns whether to delete
        it.
    """
    for path in _query(lx.machines, "/1.0/storage-pools") or []:
        pool = path.rpartition("/")[2]
        for v in _query(lx.machines, "/1.0/storage-pools/%s/volumes/custom?recursion=1" % pool) or []:
            if wanted(v["name"]) and v["config"].get(OWNER) == "yes":
                lxd.storage_volume(lx.machines, pool = pool, name = v["name"], content_type = v["content_type"], state = "absent")

def teardown(lx, spec):
    """Deletes all that a file made, with the data, but its pool.

    That is every machine of the project, also those that the file no longer has,
    their disks, the project, and the network if the file describes it. A second run
    finds nothing to do.

    Args:
      lx (struct): what connect() returned.
      spec (struct): what read() returned.

    Fails:
      When something in the project is not of this module, or the project is
      "default"; nothing is deleted then.

    Example:
      teardown(connect(spec), spec)
    """
    if spec.project == "default":
        fail("the project default stays: delete its machines with remove()")
    there = _instances(lx)
    made = {"the project " + spec.project: "/1.0/projects/" + spec.project}
    if "subnet" in spec.network:
        made["the network " + spec.network["name"]] = "/1.0/networks/" + spec.network["name"]
    found = {what: _query(lx.server, path) for what, path in made.items()}
    found.update(there or {})
    theirs = [what for what, o in found.items() if o != None and o["config"].get(OWNER) != "yes"]
    if theirs:
        fail("nothing deleted: this module did not make " + ", ".join(sorted(theirs)))
    if there != None:
        # In this order: LXD refuses to delete a disk that a machine uses, and a project
        # that is not empty. The network is outside of the project.
        remove(lx, list(there))
        _drop_volumes(lx, lambda v: True)
        lxd.project(lx.server, name = spec.project, state = "absent")
    if "subnet" in spec.network:
        lxd.network(lx.server, name = spec.network["name"], state = "absent")

def states(lx):
    """Tells how each machine of this module is.

    It changes nothing.

    Args:
      lx (struct): what connect() returned.

    Returns:
      map[string, string]: for each machine by name, its state as LXD writes it,
        such as "Running" or "Stopped". It is empty without the project.

    Example:
      log.info(str(states(lx)))
    """
    return {n: i["status"] for n, i in (_instances(lx) or {}).items() if i["config"].get(OWNER) == "yes"}

def power(lx, name, state):
    """Starts a machine, or cuts its power.

    A start waits until LXD's agent answers in the machine; its services may still
    be starting. A stop is not a shutdown: the machine has no time to write what is
    in its memory, as when a server loses its power.

    Args:
      lx (struct): what connect() returned.
      name (string): the machine.
      state (enum{running,stopped}): what it becomes.

    Returns:
      bool: False if a simulation left it undone, and True otherwise.

    Fails:
      When the project has no machine of this module with that name.

    Example:
      power(lx, "web-01", "stopped")
      power(lx, "web-01", "running")
    """
    if state not in ("running", "stopped"):
        fail("%s: state %r: want running or stopped" % (name, state))
    there = states(lx)
    if name not in there:
        fail("%s: no machine of this module in the project %s: it has %s" % (name, lx.project, ", ".join(sorted(there)) or "none"))
    # Nothing but the state is given, so nothing else of the machine changes.
    vm = lxd.instance(lx.machines, name = name, type = "virtual-machine", state = state, wait_agent = state == "running")
    return is_known(vm.out.json)
