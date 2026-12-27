"""Makes the certificates and the passwords of a cluster, for courses that install one.

  ca = authority("secrets", "etcd-shop")
  same_authority(hosts, "/etc/etcd/tls/ca.crt", ca)
  pem = certificate(h, ca, "/etc/etcd/tls/server.key", "root", "etcd", "0640", [h.address])

Each cluster has a CA of its own, whose key stays in the project, in a directory
that Git ignores. Each host makes its own private key, which never leaves it: the
host gives only the public one, and the CA signs a certificate for it. A second
run changes nothing, and renews what has less than a third of its life left.
"""

load("@op//cmd", "cmd")
load("@op//local", "local")
load("@op//pkg", "pkg")

REQUIRES = requires(sidera = "[0.18.0,)")

TOOLS = tools(provides = provides(packages = ["openssl"], tools = ["openssl"]))

# What stands for a certificate that a simulation cannot make.
UNKNOWN = "(made by the run)\n"

def authority(secrets, name):
    """Keeps the CA of a cluster in the project, and makes it if it is missing.

    Its files are SECRETS/NAME/ca.crt, for the clients of the cluster, and ca.key.
    Whoever reads the key can pose as any member.

    Args:
      secrets (string): the directory of the project for secrets. A .gitignore that
        keeps all of it out of Git is written there, if there is none.
      name (string): the directory of the cluster in it, such as "etcd-shop".

    Returns:
      struct: dir, the directory SECRETS/NAME, and pem, the certificate, which is not
        known in a simulation that would make it.

    Fails:
      As the operation local.ca: when ca.crt is there without its key, or has ended.

    Example:
      ca = authority("secrets", "etcd-shop")
    """
    _unseen(secrets)
    dir = secrets + "/" + name
    return struct(dir = dir, pem = local.ca(dest = dir + "/ca", name = name + " CA").out.certificate)

def _unseen(secrets):
    """Keeps the directory for secrets out of Git, as its own .gitignore says."""
    # one that is there and differs is somebody's, and stays
    attempt(local.write, dest = secrets + "/.gitignore", content = "*\n")

def same_authority(hosts, path, ca):
    """Refuses hosts that trust another CA already.

    A cluster that gets a new CA one member after another falls apart on the way.
    That would happen when its files are missing in this copy of the project, or when
    its certificates were given before. It changes nothing.

    Args:
      hosts (list[host]): the members.
      path (path): where a member keeps the certificate of its CA.
      ca (struct): what authority() returned.

    Fails:
      When a member has a CA with another key.

    Example:
      same_authority(hosts, "/etc/etcd/tls/ca.crt", ca)
    """
    if not is_known(ca.pem):
        return
    other = [h.name for h in hosts if cmd.query(h, src = "certs/scripts/other.sh", args = [path, ca.pem], _become = True).out.stdout]
    if other:
        fail("%s: another CA made the cluster, not the one in %s: put back the files of that directory, or give the certificates" % (", ".join(other), ca.dir))

def certificate(h, ca, key, owner, group, mode, addresses, file = "", names = []):
    """Has a host make its private key, and the CA sign a certificate for it.

    The certificate is for a server and for a client, for the name of the host,
    for more names and for the addresses. The caller writes it to the host. Its copy in the project is
    in the directory of the CA. openssl is installed on a host that has none.

    Args:
      h (host): the host.
      ca (struct): what authority() returned.
      key (path): where the host keeps its key. Its directory must be there.
      owner (string): the user the key belongs to.
      group (string): its group.
      mode (string): its mode, such as "0640". A key that is there keeps all three.
      addresses (list[string]): the IP addresses that the certificate is for.
      file (string): the name of the copy, without .crt; empty for the host's name.
        A host with two keys of one CA needs two.
      names (list[string]): more DNS names, such as that of the load balancer before
        the hosts.

    Returns:
      string: the PEM; UNKNOWN in a simulation that would make it.

    Fails:
      When another CA signed the copy that is there.

    Example:
      pem = certificate(h, ca, "/etc/etcd/tls/server.key", "root", "etcd", "0640", [h.address, "127.0.0.1"])
    """
    if cmd.query(h, script = "command -v openssl", ok_codes = [0, 1, 127]).out.exit_code:
        pkg.package(h, name = "openssl", update_cache = True, _become = True)
    cmd.ensure(h, src = "certs/scripts/key.sh", args = [key, owner, group, mode], _become = True)

    # In a simulation the key or the CA may not be there yet.
    public = cmd.query(h, src = "certs/scripts/public.sh", args = [key], _become = True).out.stdout
    if not public or not is_known(ca.pem):
        return UNKNOWN
    pem = local.certificate(dest = "%s/%s.crt" % (ca.dir, file or h.name), ca = ca.dir + "/ca", public_key = public, name = h.name, names = names, addresses = addresses).out.certificate
    return pem if is_known(pem) else UNKNOWN

def password(ca, name):
    """Keeps a random password in the project, and makes it if it is missing.

    Args:
      ca (struct): what authority() returned: the password is a file of its directory.
        A struct with dir alone, such as "secrets/etcd-shop", will do. A .gitignore
        keeps the directory above it out of Git, as with authority().
      name (string): the file.

    Returns:
      optional[secret]: the password, or None in a simulation that would make it.

    Example:
      admin = password(ca, "admin.password")
    """
    # also without a CA of its own, when nobody has called authority()
    _unseen(ca.dir.rpartition("/")[0])
    dest = ca.dir + "/" + name
    # After a run that made it there is nothing left to do. A simulation makes nothing,
    # and no operation could read the file.
    if local.password(dest = dest).changed and local.password(dest = dest).changed:
        return None
    return secret("file:" + dest)
