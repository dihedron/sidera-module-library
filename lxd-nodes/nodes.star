"""Virtual machines on LXD from a YAML file: read() checks its text, connect()
opens the project it names, and nodes() makes the machines, or completes them,
and returns their hosts. states() and power() look after them, remove() deletes
machines by name, and teardown() everything that a file made but its pool.
"""

load("@op//lxd", "lxd")
load("@std//dicts.star", "merge")
load("@std//net.star", "contains", "is_ipv4", "prefix", net_host = "host")

REQUIRES = requires(sidera = "[0.14.0,)", plugins = {"lxd": "[0.6.0,)"})

# the mark of everything the module makes: nothing else is changed or deleted
OWNER = "user.sidera-lxd-nodes"

# what the machine was made from, to tell what cannot change in place
SEED = "user.sidera-lxd-nodes-seed"

HEADER = "# Written by the module lxd-nodes of sidera-module-library: do not edit.\n"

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
    want, meaning = PATTERNS[pattern or field]
    if type(value) != "string" or not re.match(want, value):
        # not the value: it may be a private key
        fail("%s: %s%s: want %s" % (where, field, "" if field in ("key", "keys") else " %r" % (value,), meaning))

def _fields(where, given, known):
    if type(given) != "dict":
        fail("%s: want fields, not %r" % (where, given))
    for f in given:
        if f not in known:
            fail("%s: unknown field %r: want %s" % (where, f, ", ".join(known)))

def _mib(size):
    return int(size[:-3]) * {"MiB": 1, "GiB": 1024, "TiB": 1024 * 1024}[size[-3:]]

def read(text):
    """Reads the YAML text of a file of machines and checks it whole.

    It takes the text, as a module from Git cannot read the files of a project.
    """
    return check(yaml.decode(text))

def check(data):
    """Checks what a file of machines holds and fills in the defaults."""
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
        n = merge(NODE, defaults, given)
        if type(n["vars"]) == "dict" and type(defaults.get("vars", {})) == "dict":
            n["vars"] = merge(defaults.get("vars", {}), n["vars"])
        out.append(_node(n, subnet, addresses, network["name"]))
        if n["name"].lower() in names:
            fail("%s: two nodes have this name" % n["name"])
        names[n["name"].lower()] = True
    return struct(project = project, pool = pool, network = network, nodes = out)

def _node(n, subnet, addresses, network):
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
    if not contains(net, address):
        fail("%s: address %s is not in %s" % (name, address, net))
    if address in (net_host(net, 0), net_host(net, 1), net_host(net, -1)):
        fail("%s: address %s is the network's own, LXD's or the broadcast address of %s" % (name, address, net))

def connect(spec, **lxd_args):
    """The LXD of the file's project; lxd_args reach a remote LXD, as in lxd.connect."""
    return struct(
        project = spec.project,
        server = lxd.connect(owner = OWNER, **lxd_args),
        machines = lxd.connect(project = spec.project, owner = OWNER, **lxd_args),  # fails until the project is there
    )

def _query(lx, path):
    r = lxd.query(lx, path = path).out
    return json.decode(r.json) if r.exists else None

def _instances(lx):
    """The instances of the project, by name; None without the project."""
    if _query(lx.server, "/1.0/projects/" + lx.project) == None:
        return None
    return {i["name"]: i for i in _query(lx.machines, "/1.0/instances?recursion=1") or []}

def nodes(lx, spec, **options):
    """Makes the machines of the file (machines(), which takes the same options)
    and returns the set of their hosts, in the order of the file.
    """
    return hostset([host(**m) for m in machines(lx, spec, **options)])

def machines(lx, spec, key = "", restart = False, parallel = 2):
    """Makes the machines of the file that are not there, completes the others,
    and returns for each what host() takes, in the order of the file.

    key is the text of public keys, one per line, for the nodes with no keys of
    their own. restart lets it restart the machines whose changes need it.
    parallel is how many machines are made at a time.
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

    if "driver" in spec.pool:
        size = {"size": spec.pool["size"]} if "size" in spec.pool else {}
        lxd.storage_pool(lx.server, name = spec.pool["name"], driver = spec.pool["driver"], config = size)
    if "subnet" in spec.network:
        subnet = spec.network["subnet"]
        lxd.network(lx.server, name = spec.network["name"], config = {
            "ipv4.address": "%s/%d" % (net_host(subnet, 1), prefix(subnet)),
            "ipv4.nat": "true",
            "ipv6.address": "none",
        })

    if there == None:
        project = lxd.project(lx.server, name = spec.project, features = {"images": False, "profiles": True}).out
        if not is_known(project.json):
            # simulate: LXD answers nothing about a project that is not there
            log.info("in the new project %s, the machines %s" % (spec.project, ", ".join([n["name"] for n in wanted])))
            return [dict(_host(n), address = n["address"] or project.json) for n in wanted]

    out = []
    for i in range(0, len(wanted), parallel):
        out += join([spawn(_machine, lx.machines, spec, n, (there or {}).get(n["name"]), prefixes, restart) for n in wanted[i:i + parallel]])
    names = [n["name"] for n in wanted]
    left = sorted([m for m, i in (there or {}).items() if m not in names and i["config"].get(OWNER) == "yes"])
    if left:
        log.warn("not in the file any more, and left as they are: " + ", ".join(left))
    return out

def _host(n):
    return {f: n[f] for f in ["name", "user", "become", "groups", "vars"]}

def _seed(n):
    return {f: n[f] for f in ["image", "user", "become", "keys", "packages", "timezone", "cloud_init"]}

def _changeable(lx, spec, n, have):
    """Refuses what only a new machine can have."""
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
        lxd.storage_volume(lx, pool = spec.pool["name"], name = "%s-%s" % (name, d["name"]), content_type = "block", size = d["size"])
        devices[d["name"]] = {"type": "disk", "pool": spec.pool["name"], "source": "%s-%s" % (name, d["name"])}

    def keep(state, config = {}, devices = {}, wait_agent = False):
        return lxd.instance(lx, name = name, type = "virtual-machine", image = n["image"], profiles = [], state = state,
                            config = config, devices = devices, wait_agent = wait_agent, _timeout = "30m").out

    if n["networks"] and (not have or stop):
        # LXD gives the interfaces their MAC addresses, which cloud-init must know before the start
        if stop:
            keep("stopped")
        made = keep("stopped", config, devices)
        if is_known(made.json):
            config["cloud-init.network-config"] = _network_config(n, json.decode(made.json), prefixes)
    elif stop:
        keep("stopped")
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
    """The text cloud-init gets: the account, the packages, and cloud_init last."""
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
    """eth0 by DHCP, and the networks of the file at their addresses, with no route."""
    addresses = {w["name"]: "%s/%d" % (w["address"], prefix(prefixes[w["name"]])) for w in n["networks"]}
    out = []
    for dev, d in sorted(instance["devices"].items()):
        if d["type"] == "nic":
            subnet = {"type": "dhcp"} if dev == "eth0" else {"type": "static", "address": addresses[d["network"]]}
            out.append({"type": "physical", "name": dev, "mac_address": instance["config"]["volatile.%s.hwaddr" % dev], "subnets": [subnet]})
    return yaml.encode({"version": 1, "config": out})

def _inside_run(lx, name, argv):
    r = lxd.exec_query(lx, instance = name, argv = argv, _timeout = "5m").out
    if r.rc != 0:
        fail("%s: %s: %s" % (name, " ".join(argv[-1:]), r.stderr.strip()))
    return r.stdout

def _ready(lx, spec, n):
    """Waits for cloud-init, mounts the disks and waits for sshd."""
    name = n["name"]
    r = lxd.exec_query(lx, instance = name, argv = ["cloud-init", "status", "--wait"], _timeout = "20m").out
    if r.rc not in (0, 2):  # 2: done, with warnings
        fail("%s: cloud-init did not finish: lxc --project %s exec %s -- cat /var/log/cloud-init-output.log" % (name, spec.project, name))
    disk = template.render(src = "lxd-nodes/scripts/disk.sh")
    for d in n["disks"]:
        if "mount" not in d:
            continue
        argv = lambda what: ["sh", "-c", disk, "disk.sh", what, d["name"], d["mount"], d["filesystem"]]
        r = lxd.exec_query(lx, instance = name, argv = argv("check"), _timeout = "2m").out
        if r.rc == 3:
            r = lxd.exec(lx, instance = name, argv = argv("apply"), _timeout = "30m").out
        if r.rc != 0:
            fail("%s: %s" % (name, r.stderr.strip()))
    r = lxd.exec_query(lx, instance = name, argv = ["sh", "-c", template.render(src = "lxd-nodes/scripts/listening.sh")], _timeout = "2m").out
    if r.rc != 0:
        fail("%s: %s" % (name, r.stderr.strip()))

def _address(lx, name, instance):
    """The IPv4 address of eth0: the one of the file, or the one DHCP gave."""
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

def fleet(made):
    """The text of a fleet file with what machines() returned, a line for each host."""
    out = [HEADER]
    for g in sorted({g: True for m in made for g in m["groups"]}):
        out.append("group(%r)" % g)
    for m in made:
        rest = ", ".join(["%s = %r" % (k, m[k]) for k in ["address", "user", "become", "groups", "vars", "host_key"]])
        out.append("host(%r, %s)" % (m["name"], rest))
    return "\n".join(out) + "\n"

def remove(lx, names, volumes = False):
    """Deletes machines of this module by name, and with volumes their disks."""
    there = _instances(lx)
    if there == None:
        fail("LXD has no project %s" % lx.project)
    for name in names:
        if name in there and there[name]["config"].get(OWNER) != "yes":
            fail("%s: this module did not make it" % name)
    join([spawn(lxd.instance, lx.machines, name = name, type = "virtual-machine", state = "absent") for name in names])
    if volumes:
        # NODE-DISK: a disk has no - in its name
        _drop_volumes(lx, lambda v: v.rpartition("-")[0] in names)

def _drop_volumes(lx, wanted):
    """Deletes the disks of this module whose names wanted() accepts."""
    for path in _query(lx.machines, "/1.0/storage-pools") or []:
        pool = path.rpartition("/")[2]
        for v in _query(lx.machines, "/1.0/storage-pools/%s/volumes/custom?recursion=1" % pool) or []:
            if wanted(v["name"]) and v["config"].get(OWNER) == "yes":
                lxd.storage_volume(lx.machines, pool = pool, name = v["name"], content_type = v["content_type"], state = "absent")

def teardown(lx, spec):
    """Deletes the machines of the project, their disks, the project, and the
    network if the file makes it. Everything has to be this module's."""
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
        remove(lx, list(there))
        _drop_volumes(lx, lambda v: True)
        lxd.project(lx.server, name = spec.project, state = "absent")
    if "subnet" in spec.network:
        lxd.network(lx.server, name = spec.network["name"], state = "absent")

def states(lx):
    """The machines of this module by name, and the state of each in LXD, such as Running or Stopped."""
    return {n: i["status"] for n, i in (_instances(lx) or {}).items() if i["config"].get(OWNER) == "yes"}

def power(lx, name, state):
    """Starts a machine (running) and waits for it, or stops it as if its power
    was cut (stopped). Returns False if a simulation left it undone."""
    if state not in ("running", "stopped"):
        fail("%s: state %r: want running or stopped" % (name, state))
    there = states(lx)
    if name not in there:
        fail("%s: no machine of this module in the project %s: it has %s" % (name, lx.project, ", ".join(sorted(there)) or "none"))
    vm = lxd.instance(lx.machines, name = name, type = "virtual-machine", state = state, wait_agent = state == "running")
    return is_known(vm.out.json)
