"""What the modules that make machines from a YAML file have in common.

Each of them, such as lxd-nodes, reads a file of nodes, makes the machines with
the API of one cloud, and gives back their hosts. The checks of the fields that
are the same everywhere are here, with what cloud-init gets at the first start
and the fleet file for later courses.
"""

load("@op//local", "local")

REQUIRES = requires(sidera = "[0.18.0,)")

# What each text of a file must look like, and the words that say so in an error.
# The names go into APIs and into scripts, so nothing else passes. A module adds its
# own to these.
PATTERNS = {
    "name": (r"[A-Za-z]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?$", "letters, digits and -, at most 63, as a host name"),
    "user": (r"[a-z_][a-z0-9_-]{0,31}$", "a login name"),
    "become": (r"(sudo|doas)$", "sudo or doas"),
    "timezone": (r"[A-Za-z0-9_+-]+(/[A-Za-z0-9_+-]+)*$", "a time zone, such as Europe/Rome"),
    "size": (r"[1-9][0-9]*(MiB|GiB|TiB)$", "a size, such as 100GiB"),
    "mount": (r"(/[A-Za-z0-9_-][A-Za-z0-9._-]*)+$", "an absolute path"),
    "filesystem": (r"(ext4|xfs)$", "ext4 or xfs"),
    # no -: the volume of a disk is named NODE-DISK, and its serial number is cut at 20
    "disks.name": (r"[a-z][a-z0-9]{0,15}$", "lower-case letters and digits, at most 16"),
    "group": (r"[A-Za-z_][A-Za-z0-9_.-]*$", "a name of a group"),
    "package": (r"[A-Za-z0-9][A-Za-z0-9.+_:~=*-]*$", "a name of a package"),
    "key": (r"(ssh-|ecdsa-|sk-)[A-Za-z0-9@.-]+ [A-Za-z0-9+/=]+( [^\n]*)?$", "an OpenSSH public key"),
}

# The fields that every node has, whatever the cloud, with their defaults: the
# account, the place in the fleet and what cloud-init does. None is no value.
ACCOUNT = {
    "user": "deploy",
    "become": "sudo",
    "keys": [],
    "groups": [],
    "vars": {},
    "packages": [],
    "timezone": None,
    "cloud_init": {},
}

# The types of the fields of ACCOUNT that are not text.
ACCOUNT_TYPES = {"keys": "list", "groups": "list", "packages": "list", "vars": "dict", "cloud_init": "dict"}

def check_text(where, field, value, patterns = PATTERNS, pattern = None):
    """Fails unless a value is a text of the right form.

    Args:
      where (string): what the error begins with, such as the name of the node.
      field (string): the field, a key of patterns.
      value (any): the value given.
      patterns (dict): for each field, its regular expression and the words for it.
      pattern (optional[string]): the key of patterns, if it is not field.

    Fails:
      With a message that names the field and says what it takes. It leaves out the
      value of a key, which may be a private one.

    Example:
      check_text("web-01", "user", node["user"])
    """
    want, meaning = patterns[pattern or field]
    if type(value) != "string" or not re.match(want, value):
        # not the value: it may be a private key
        fail("%s: %s%s: want %s" % (where, field, "" if field in ("key", "keys") else " %r" % (value,), meaning))

def check_fields(where, given, known):
    """Fails unless given is a dict with known keys only.

    Args:
      where (string): what the error begins with.
      given (any): the value given.
      known (list[string]): the keys it may have.

    Fails:
      With the unknown field, and the ones there are.

    Example:
      check_fields("network", data["network"], ["name", "subnet"])
    """
    if type(given) != "dict":
        fail("%s: want fields, not %r" % (where, given))
    for f in given:
        if f not in known:
            fail("%s: unknown field %r: want %s" % (where, f, ", ".join(known)))

def check_types(name, node, types):
    """Fails unless the fields of a node have their types.

    Args:
      name (string): the node, for the error.
      node (dict): the node, with every field in it.
      types (map[string, string]): for each field, int, list, dict or bool.

    Fails:
      With the field, and what it takes.

    Example:
      check_types("web-01", node, {"cpus": "int"})
    """
    for f, t in types.items():
        if type(node[f]) != t:
            fail("%s: %s: want %s, not %r" % (name, f, {"int": "a number", "list": "a list", "dict": "fields", "bool": "true or false"}[t], node[f]))

def check_account(name, node):
    """Fails unless the fields of ACCOUNT are right in a node.

    Args:
      name (string): the node, for the error.
      node (dict): the node, with every field of ACCOUNT in it.

    Fails:
      With the field, and what it takes; and for the user root.

    Example:
      check_account("web-01", merge(ACCOUNT, node))
    """
    for f in ["user", "become"]:
        check_text(name, f, node[f])
    if node["timezone"] != None:
        check_text(name, "timezone", node["timezone"])
    check_types(name, node, ACCOUNT_TYPES)
    if node["user"] == "root":
        fail("%s: user: want an account of its own, not root" % name)
    for f, one in [("keys", "key"), ("groups", "group"), ("packages", "package")]:
        for v in node[f]:
            check_text(name, f, v, pattern = one)

def check_disks(name, disks, taken = []):
    """Checks the disks of a node, and fills in their file systems.

    Args:
      name (string): the node, for the error.
      disks (list[dict]): the disks, with name, size, and mount and filesystem for
        one that is mounted.
      taken (list[string]): names that a disk cannot have.

    Returns:
      list[dict]: copies, as the disks may come from defaults that the nodes share.

    Fails:
      With the field that is wrong, or the name or directory that is there twice.

    Example:
      node["disks"] = check_disks("db-01", node["disks"])
    """
    out = [dict(d) if type(d) == "dict" else d for d in disks]
    seen = {}
    for d in out:
        where = "%s: disks" % name
        check_fields(where, d, ["name", "size", "mount", "filesystem"])
        check_text(where, "name", d.get("name"), pattern = "disks.name")
        check_text(where, "size", d.get("size"))
        if d["name"] in taken:
            fail("%s: %s is a name of the machine's own" % (where, d["name"]))
        if "mount" in d:
            check_text(where, "mount", d["mount"])
            d["filesystem"] = d.get("filesystem", "ext4")
            check_text(where, "filesystem", d["filesystem"])
        elif "filesystem" in d:
            fail("%s: %s: filesystem without mount" % (where, d["name"]))
        for key in [d["name"]] + ([d["mount"]] if "mount" in d else []):
            if key in seen:
                fail("%s: %s is there twice" % (where, key))
            seen[key] = True
    return out

def user_data(node):
    """Writes the text that cloud-init reads at the first start of a machine.

    It has the account with its keys, the packages and the script that lets the
    account become root; cloud_init of the node comes last.

    Args:
      node (dict): the node, with every field of ACCOUNT in it.

    Returns:
      string: the user data, which begins with #cloud-config.

    Example:
      openstack.server(os, name = "web-01", user_data = user_data(node))
    """
    data = {
        "ssh_pwauth": False,
        "package_update": True,
        "packages": [node["become"], "openssh-server", "e2fsprogs", "xfsprogs"] + node["packages"],
        "users": [{
            "name": node["user"],
            "shell": "/bin/sh",
            # "*" is no password, but no locked account either, which some sshd refuse
            "lock_passwd": False,
            "passwd": "*",
            "ssh_authorized_keys": node["keys"],
        }],
        "runcmd": [["sh", "-c", template.render(src = "platform/scripts/access.sh"), "access.sh", node["user"], node["become"]]],
    }
    if node["timezone"]:
        data["timezone"] = node["timezone"]
    for k, v in node["cloud_init"].items():
        data[k] = data[k] + v if type(data.get(k)) == "list" and type(v) == "list" else v
    return "#cloud-config\n" + yaml.encode(data)

def fleet_text(made, header):
    """Writes the text of a fleet file for machines.

    It has a line for each group and one for each host, with its key, so that the
    courses that come later need nothing else. It holds the variables too: keep
    secrets out of them.

    Args:
      made (list[dict]): for each machine, what host() takes. It may have jump,
        and ssh_key, a secret(), of which the reference is written.
      header (string): the first lines, by which the module knows its own file.

    Returns:
      string: the text, for local.write.

    Example:
      local.write(dest = "fleet.star", content = fleet_text(made, HEADER), mode = "0600", overwrite = True)
    """
    out = [header]
    for g in sorted({g: True for m in made for g in m["groups"]}):
        out.append("group(%r)" % g)
    for m in made:
        rest = ", ".join(["%s = %r" % (k, m[k]) for k in ["address", "user", "become", "groups", "vars", "host_key"]])
        if "jump" in m:
            rest += ", jump = %r" % m["jump"]
        if "ssh_key" in m:
            rest += ", ssh_key = secret(%r)" % m["ssh_key"].ref
        out.append("host(%r, %s)" % (m["name"], rest))
    return "\n".join(out) + "\n"

def key_pair(secrets, comment):
    """Makes the SSH key pair of a project, in a directory that Git leaves out.

    A pair that is there is kept.

    Args:
      secrets (string): the directory of the project; the pair is ssh and ssh.pub.
      comment (string): the comment of the public key, such as the project's name.

    Returns:
      struct: public, the text of the public key, and private, the secret() for
        ssh_key of the hosts.

    Example:
      pair = key_pair("secrets", "shop")
    """
    # a .gitignore that is there and differs is somebody's, and stays
    attempt(local.write, dest = secrets + "/.gitignore", content = "*\n")
    public = local.ssh_key(dest = secrets + "/ssh", comment = comment).out.public_key
    if not is_known(public):
        # simulate: no machine that is there can have a key that is not made yet
        public = "ssh-ed25519 AAAA made-by-the-run"
    return struct(public = public, private = secret("file:%s/ssh" % secrets))
