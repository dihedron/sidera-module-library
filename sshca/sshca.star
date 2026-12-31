"""Hosts that let sidera in with SSH certificates, and not with a key that lasts.

A store such as OpenBao signs a certificate for each run, for some minutes. This makes
the sshd of a host trust the store's authority, and proves that sidera gets in that way
before anything else is taken away.

  trust(h, ["ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAI..."])
  certificate_login(h)
"""

load("@op//cmd", "cmd")
load("@op//file", "file")

REQUIRES = requires(sidera = "[0.29.0,)")

TOOLS = tools(
    required = ["grep"],
    optional = ["rc-service", "sshd", "systemctl"],
)

# The file on the hosts with the public keys of the authorities.
AUTHORITIES = "/etc/ssh/sidera_ca.pub"

def _config(h, name, settings):
    """Puts settings of sshd in a file of their own; none removes the file."""
    return cmd.ensure(
        h,
        src = "sshca/scripts/config.sh",
        args = [name] + ["%s %s" % (k.lower(), v) for k, v in settings],
        env = {"TEXT": "\n".join(["%s %s" % s for s in settings])},
        _become = True,
    ).changed

def _by_certificate(h):
    """Whether the connection to a host signed in with a certificate; Unknown in a simulation of a new host."""
    said = cmd.query(h, src = "sshca/scripts/how.sh").out.stdout
    return "-cert-v01@openssh.com" in said if is_known(said) else said

def trust(h, authorities):
    """Makes sshd accept the certificates of some authorities.

    The certificate has to name the account that signs in. Keys and passwords go on
    working: this takes nothing away. sshd also tells each session how it signed in,
    with ExposeAuthInfo, which certificate_login() reads.

    Args:
      h (host): the host. Nothing trusts the authority yet, so its fleet names an
        ssh_key or a password, or no rule of ssh.certificates fits it.
      authorities (list[string]): the public keys, such as "ssh-ed25519 AAAA...". One that
        is not here is not trusted any longer; to change it, have both for a while.

    Returns:
      bool: whether something changed.

    Fails:
      When a key cannot be one. With precondition when the configuration of sshd has a
      mistake already, does not include /etc/ssh/sshd_config.d, or names other
      authorities. A change that sshd refuses is undone.

    Example:
      trust(h, ["ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAI..."])
    """
    if type(authorities) != "list" or not authorities:
        fail("authorities: want a list with at least one public key; no_trust() removes them")
    for k in authorities:
        if type(k) != "string" or not re.match(r"[a-z][a-z0-9@.-]+ AAAA[A-Za-z0-9+/]+=*( [ -~]*)?$", k) or "-cert-" in k.split(" ")[0]:
            fail('authorities: %r: want a type and a public key, such as "ssh-ed25519 AAAA..."' % (k,))
    # first: sshd reads this file at each login, and must not name one that is missing
    keys = file.content(h, path = AUTHORITIES, data = "\n".join(authorities) + "\n", mode = "0644", owner = "root", _become = True)
    settings = _config(h, "ca", [("TrustedUserCAKeys", AUTHORITIES), ("ExposeAuthInfo", "yes")])
    return keys.changed or settings

def certificate_login(h, host_key = None):
    """Signs in to a host with a certificate, on a connection of its own, and proves it.

    It changes nothing. The connection leaves out the ssh_key and the password that the
    fleet has for the host, so that the rule of ssh.certificates in sidera.yaml counts.
    That sidera gets in is not enough: sshd has to say that a certificate did it.

    Args:
      h (host): a host that trust() was applied to.
      host_key (optional[string]): the public keys of the host, if the fleet has them and
        known_hosts does not.

    Fails:
      With precondition when the store does not sign, when the host does not let sidera
      in, or when sidera got in with a key, as no rule fits the host. A simulation does
      not fail: it cannot know what the host would say once trust() has run.

    Example:
      certificate_login(h)
    """
    other = host(
        h.name + "-certificate",
        address = h.address,
        port = h.port,
        user = h.user,
        become = h.become,
        groups = list(h.groups),
        jump = h.jump,
        host_key = host_key,
    )
    tried = attempt(_by_certificate, other)
    problem = ""
    if tried.error:
        problem = tried.error.message
    elif is_known(tried.value) and not tried.value:
        problem = "sidera got in, but not with a certificate: does a rule of ssh.certificates in sidera.yaml fit the host, by its groups and not by its name, and did trust() run?"
    cmd.ensure(h, src = "sshca/scripts/proven.sh", env = {"PROBLEM": problem})

def no_passwords(h, host_key = None):
    """Turns passwords off for everybody who signs in to a host with SSH.

    It signs in with a certificate first, so it cannot lock sidera out. A Match block of
    sshd_config that allows some accounts a password stays as it is.

    Args:
      h (host): the host.
      host_key (optional[string]): as for certificate_login().

    Returns:
      bool: whether something changed.

    Fails:
      As certificate_login(), before anything changes. With precondition when another
      setting of sshd wins.

    Example:
      no_passwords(h)
    """
    certificate_login(h, host_key = host_key)
    return _config(h, "passwords", [("PasswordAuthentication", "no"), ("KbdInteractiveAuthentication", "no")])

def no_trust(h):
    """Takes back what trust() and no_passwords() did.

    Args:
      h (host): the host. Its fleet names an ssh_key or a password that works.

    Returns:
      bool: whether something changed.

    Fails:
      When sidera itself is signed in with a certificate, as it would lock itself out.

    Example:
      no_trust(h)
    """
    by = _by_certificate(h)
    if is_known(by) and by:
        fail("%s: sidera is signed in with a certificate, and would lock itself out: give the host an ssh_key or a password in the fleet first" % h.name)
    passwords = _config(h, "passwords", [])
    settings = _config(h, "ca", [])
    keys = file.absent(h, path = AUTHORITIES, _become = True)
    return passwords or settings or keys.changed
