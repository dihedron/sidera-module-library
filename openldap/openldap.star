"""Makes an OpenLDAP directory on one host, or on two or three that replicate.

slapd comes from the distribution's packages and serves ldaps:// with the
certificates given. Every host accepts writes. The hosts run Debian, a RHEL-like
system, Alpine, FreeBSD or OpenBSD, in any mix, all with the same configuration.

  s = ldap_settings("example.org", secret("env:LDAP_ADMIN"), ca, certs, keys)
  directory(hosts, s)
  account(hosts, "cn=app,ou=services," + s.base, secret("env:APP_LDAP"))

Certificates and keys are given as their contents (keys as secrets), not as
paths: a module from Git reads the files of its own repository, not those of
the project that loads it.
"""

load("@op//cmd", "cmd")
load("@op//file", "file")
load("@op//local", "local")
load("@op//pkg", "pkg")
load("@op//service", "service")
load("//platform/platform.star", "daemon", "platforms", "running")

REQUIRES = requires(sidera = "[0.13.0,)")

TOOLS = tools(
    required = ["grep", "head", "sort"],
    optional = ["debconf-set-selections", "debconf-show"],
    provides = provides(
        packages = ["epel-release", "ldap-utils", "openldap", "openldap-back-mdb", "openldap-clients", "openldap-overlay-syncprov", "openldap-server--", "openldap-servers", "openldap26-server", "slapd"],
        tools = ["ldapadd", "ldappasswd", "ldapsearch", "ldapwhoami", "slapcat"],
    ),
)

# The name of the module's own service on Linux; service_of() gives it on any system.
# The packages' services differ from it, and stay off.
SERVICE = "iam-openldap"

def service_of(p):
    """Gives the name of the module's service on a platform.

    Args:
      p (struct): the platform, from platforms().

    Returns:
      string: iam-openldap on Linux, iam_openldap on a BSD.

    Example:
      service.service(h, name = service_of(ps[h.name]), state = "restarted", _become = True)
    """
    return SERVICE if p.kernel == "linux" else SERVICE.replace("-", "_")

# What the packages of each family call things, and where they put them. others: the
# data of a directory made by the package, or by hand. run_dir and socket_dir: where
# ldapi:/// is. overlays: the replication is a module to load; the BSDs have it built
# in.
LAYOUTS = {
    "debian": struct(
        slapd = "/usr/sbin/slapd", overlays = True,
        packages = ["slapd", "ldap-utils"], etc = "/etc/ldap", user = "openldap", modules = "/usr/lib/ldap",
        data = "/var/lib/ldap/iam", others = ["/var/lib/ldap/data.mdb"], run_dir = "slapd", socket_dir = "",
    ),
    "redhat": struct(
        slapd = "/usr/sbin/slapd", overlays = True,
        packages = ["openldap-servers", "openldap-clients"], etc = "/etc/openldap", user = "ldap", modules = "",
        data = "/var/lib/ldap/iam", others = ["/var/lib/ldap/data.mdb"], run_dir = "", socket_dir = "",
    ),
    "alpine": struct(
        slapd = "/usr/sbin/slapd", overlays = True,
        packages = ["openldap", "openldap-back-mdb", "openldap-overlay-syncprov", "openldap-clients"], etc = "/etc/openldap", user = "ldap", modules = "/usr/lib/openldap",
        data = "/var/lib/openldap/iam", others = ["/var/lib/openldap/openldap-data/data.mdb"], run_dir = "", socket_dir = "/var/lib/openldap/run",
    ),
    "freebsd": struct(
        slapd = "/usr/local/libexec/slapd", overlays = False,
        packages = ["openldap26-server"], etc = "/usr/local/etc/openldap", user = "ldap", modules = "",
        data = "/var/db/openldap-data/iam", others = ["/var/db/openldap-data/data.mdb"], run_dir = "openldap", socket_dir = "",
    ),
    "openbsd": struct(
        slapd = "/usr/local/libexec/slapd", overlays = False,
        packages = ["openldap-server--"], etc = "/etc/openldap", user = "_openldap", modules = "",
        data = "/var/openldap-data/iam", others = ["/var/openldap-data/data.mdb"], run_dir = "", socket_dir = "",
    ),
}

def base_of(domain):
    """Gives the base DN of a DNS domain.

    Args:
      domain (string): the domain, such as "example.org".

    Returns:
      string: the DN, such as "dc=example,dc=org".

    Fails:
      When the domain is empty, or a part of it is.

    Example:
      people = "ou=people," + base_of("example.org")
    """
    parts = domain.split(".")
    if not domain or "" in parts:
        fail("openldap: invalid domain %r" % domain)
    return ",".join(["dc=" + p for p in parts])

def ldap_settings(domain, admin_password, ca, certs, keys, replicator_password = None, organization = "", tree = None, epel = False):
    """Collects what a directory needs, for directory().

    Args:
      domain (string): its DNS domain, which gives the base DN.
      admin_password (secret): the password of cn=admin,BASE, who may do everything.
      ca (string): the PEM of the CA that signed the certificates of the hosts.
      certs (map[string, string]): by the name of the host, the PEM of each one's
        certificate: for the names that clients use and, with several hosts, for its
        address in the fleet too.
      keys (map[string, secret]): by the name of the host, the key of each.
      replicator_password (secret): the password of cn=replicator,BASE, with which the
        hosts read each other. Needed with several hosts.
      organization (string): the o of the base entry; empty means the domain.
      tree (any): the entries to add once, as LDIF, such as tree() makes: a string, or a
        secret if it holds passwords. None adds nothing.
      epel (bool): on RHEL-like hosts, enable the EPEL repository, which has the
        server. Without it, a repository of the host must have it.

    Returns:
      struct: the settings, with a field for each argument, and base, the base DN.

    Fails:
      When the domain is not valid.

    Example:
      s = ldap_settings(
          domain = "example.org",
          admin_password = secret("env:LDAP_ADMIN"),
          ca = read("ca.crt"),
          certs = {h.name: read(h.name + ".crt") for h in hosts},
          keys = {h.name: secret("file:pki/%s.key" % h.name) for h in hosts},
          tree = tree("dc=example,dc=org"),
      )
    """
    return struct(
        domain = domain, base = base_of(domain), admin_password = admin_password,
        ca = ca, certs = certs, keys = keys, replicator_password = replicator_password, organization = organization or domain, tree = tree, epel = epel,
    )

def tree(base, people = {}, groups = {}, services = {}, mail_domain = ""):
    """Makes the LDIF of a tree: ou=people, ou=groups and ou=services under a base.

    Args:
      base (string): the base DN, as base_of() gives it.
      people (map[string, secret]): by uid, the password of each person, an
        inetOrgPerson whose names are the uid too.
      groups (map[string, list[string]]): by cn, the uids of the members of each group, a
        groupOfNames.
      services (map[string, secret]): by cn, the password of each account that an
        application binds as, a simpleSecurityObject.
      mail_domain (string): gives each person the mail uid@mail_domain; empty gives
        none.

    Returns:
      any: the LDIF, for ldap_settings(): a string, or a secret when it has passwords.

    Fails:
      When a group has no members, or one that is not in people.

    Example:
      tree(
          base_of("example.org"),
          people = {"ada": secret("env:ADA")},
          groups = {"admins": ["ada"]},
          mail_domain = "example.org",
      )
    """
    lines = []
    data = {}
    for ou in ["people", "groups", "services"]:
        lines.append("dn: ou=%s,%s\nobjectClass: organizationalUnit\nou: %s\n" % (ou, base, ou))
    for i, cn in enumerate(sorted(services)):
        lines.append("dn: cn=%s,ou=services,%s\nobjectClass: organizationalRole\nobjectClass: simpleSecurityObject\ncn: %s\nuserPassword: {{.s%d}}\n" % (cn, base, cn, i))
        data["s%d" % i] = services[cn]
    for i, uid in enumerate(sorted(people)):
        mail = "mail: %s@%s\n" % (uid, mail_domain) if mail_domain else ""
        lines.append("dn: uid=%s,ou=people,%s\nobjectClass: inetOrgPerson\nuid: %s\ncn: %s\nsn: %s\n%suserPassword: {{.p%d}}\n" % (uid, base, uid, uid, uid, mail, i))
        data["p%d" % i] = people[uid]
    for cn in sorted(groups):
        members = groups[cn]
        if not members:
            fail("openldap: group %s has no members, which groupOfNames needs" % cn)
        for m in members:
            if m not in people:
                fail("openldap: group %s: no person %s" % (cn, m))
        lines.append("dn: cn=%s,ou=groups,%s\nobjectClass: groupOfNames\ncn: %s\n%s" % (cn, base, cn, "".join(["member: uid=%s,ou=people,%s\n" % (m, base) for m in members])))
    # With a password in it, what this gives is a secret, and no log shows it.
    return template.render("\n".join(lines), **data)

def system(h, p, s):
    """Installs the packages of OpenLDAP on one host.

    Args:
      h (host): the host.
      p (struct): its platform, from platforms().
      s (struct): what ldap_settings() returned.

    Returns:
      struct: what the family calls things, from LAYOUTS.

    Fails:
      When no repository of the host has the server.

    Example:
      layout = system(h, ps[h.name], s)
    """
    # Debian's package makes a directory of its own unless it is told not to.
    if p.family == "debian":
        cmd.ensure(h, src = "openldap/scripts/preseed.sh", _become = True)
    elif p.family == "redhat" and s.epel:
        pkg.package(h, name = "epel-release", _become = True)
    f = LAYOUTS[p.family]
    for i, name in enumerate(f.packages):
        pkg.package(h, name = name, update_cache = i == 0, _become = True)
    return f

def directory(hosts, s):
    """Makes the directory, or brings it to its settings.

    It adds the base entry, the accounts cn=admin and cn=replicator, and the tree if
    its first entry is missing. A change of the settings restarts one host after
    another, so clients go on with the others. Naming more hosts than before copies
    the directory to the new ones. A second run changes nothing. A person or an
    account that somebody changed or added in the directory stays as it is.

    Args:
      hosts (list[host]): 1, 2 or 3, always in the same order, which gives each its
        server ID: add a new one at the end.
      s (struct): what ldap_settings() returned.

    Fails:
      Before anything changes: for another number of hosts, a host without a
      certificate or a key, several hosts without replicator_password, a system that
      is not supported, a host with a directory that this module did not make, or
      hosts with directories made apart. Later: when slapd does not answer within 30
      seconds, or the hosts do not hold the same within two minutes.

    Example:
      directory(hosts, ldap_settings("example.org", secret("env:LDAP_ADMIN"), ca, certs, keys))
    """
    if len(hosts) not in [1, 2, 3]:
        fail("openldap: %d hosts: a directory has 1, 2 or 3" % len(hosts))
    for h in hosts:
        if h.name not in s.certs or h.name not in s.keys:
            fail("openldap: no certificate or key for %s" % h.name)
    if len(hosts) > 1 and s.replicator_password == None:
        fail("openldap: several hosts need a replicator_password")
    ps = platforms(hosts, sorted(LAYOUTS), "openldap")
    for h in hosts:
        for path in LAYOUTS[ps[h.name].family].others:
            if file.stat(h, path = path, _become = True).out.exists:
                fail("openldap: %s has a directory that this module did not make, in %s: export it with slapcat, move it away, and give its entries as the tree" % (h.name, path.rpartition("/")[0]))
    # Two copies of one directory have the same ID in the base entry; two directories
    # made apart do not, and would never agree.
    ids = {h.name: base_id(h, ps[h.name], s) for h in hosts}
    made = [h for h in hosts if ids[h.name]]
    if len({ids[h.name]: True for h in made}) > 1:
        fail("openldap: %s have directories made apart, which cannot replicate: keep one, and move the data of the others away" % ", ".join([h.name for h in made]))
    join([spawn(system, h, ps[h.name], s) for h in hosts])
    # one after another: clients go on with the others
    for i, h in enumerate(hosts):
        server(h, ps[h.name], s, i + 1, [o for o in hosts if o.name != h.name])

    # entries are made on one host only, one that has them already if there is
    # any, and reach the others by replication
    first = made[0] if made else hosts[0]
    dc = s.domain.split(".")[0]
    add(first, "dn: %s\nobjectClass: top\nobjectClass: dcObject\nobjectClass: organization\no: %s\ndc: %s" % (s.base, s.organization, dc))
    account([first], "cn=admin," + s.base, s.admin_password)
    if len(hosts) > 1:
        account([first], "cn=replicator," + s.base, s.replicator_password)
    if s.tree != None:
        add(first, s.tree)
    # Only then is the directory the same wherever a client asks.
    retry(lambda: in_sync(hosts, s.base), attempts = 60, delay = "2s")

def base_id(h, p, s):
    """Finds the ID of the base entry in the module's own database on a host.

    It reads the database itself, so slapd may be stopped.

    Args:
      h (host): the host.
      p (struct): its platform, from platforms().
      s (struct): what ldap_settings() returned.

    Returns:
      string: the entryUUID; empty when there is no database, or no such entry.

    Fails:
      When the host does not answer.

    Example:
      has_data = base_id(h, ps[h.name], s) != ""
    """
    f = LAYOUTS[p.family]
    if not file.stat(h, path = f.data + "/data.mdb", _become = True).out.exists:
        return ""
    return cmd.query(h, src = "openldap/scripts/base-id.sh", args = [f.etc + "/iam.conf", s.base], _become = True).out.stdout.strip()

def server(h, p, s, id, others):
    """Writes the files and the service of one host, and starts it.

    Args:
      h (host): the host.
      p (struct): its platform, from platforms().
      s (struct): what ldap_settings() returned.
      id (int): its server ID, from 1.
      others (list[host]): the hosts that it replicates from.

    Fails:
      When slapd does not answer within 30 seconds.

    Example:
      server(hosts[0], ps[hosts[0].name], s, 1, hosts[1:])
    """
    f = LAYOUTS[p.family]
    tls = f.etc + "/tls"
    # The user of slapd reads the key, and only root changes it.
    file.directory(h, path = tls, owner = "root", group = f.user, mode = "0750", _become = True)
    # as the user the package gives the parent to
    file.directory(h, path = f.data, mode = "0700", _become = f.user)
    if f.socket_dir:
        file.directory(h, path = f.socket_dir, mode = "0755", _become = f.user)
    conf = template.render(
        local.read(src = "openldap/templates/slapd.conf").out.content,
        schemas = ["core", "cosine", "inetorgperson", "nis"], etc = f.etc, modules = f.modules, tls = tls, base = s.base, data = f.data,
        overlays = f.overlays, id = id, others = [o.address for o in others], replicator = s.replicator_password if others else "")
    # What slapd reads when it starts: the certificates, the configuration and the
    # service. Any of them that changes asks for a restart.
    changed = [
        file.content(h, path = tls + "/ca.crt", data = s.ca, mode = "0644", _become = True).changed,
        file.content(h, path = tls + "/server.crt", data = s.certs[h.name], mode = "0644", _become = True).changed,
        file.content(h, path = tls + "/server.key", secret_data = s.keys[h.name], mode = "0640", group = f.user, _become = True).changed,
        file.content(h, path = f.etc + "/iam.conf", mode = "0640", group = f.user, _become = True, **({"secret_data": conf} if type(conf) == "secret" else {"data": conf})).changed,
        # slapd opens its ports as root, and then changes to its user
        daemon(h, p, service_of(p), description = "OpenLDAP", command = f.slapd, user = "root", run_dir = f.run_dir, nofile = 65536, confined = True,
               args = ["-d", "0", "-u", f.user, "-g", f.user, "-f", f.etc + "/iam.conf", "-h", "ldap:/// ldaps:/// ldapi:///"]),
    ]
    if p.family == "debian":
        # its package's own service, which has no configuration
        service.service(h, name = "slapd", state = "stopped", enabled = False, _become = True)
    running(h, p, service_of(p), restart = any(changed))
    retry(lambda: answers(h), attempts = 30, delay = "1s")

def add(h, ldif):
    """Adds entries to the directory, once.

    It looks for the first entry only: when that one is there, nothing is added or
    changed.

    Args:
      h (host): a host of the directory; the others get the entries from it.
      ldif (any): the entries, as LDIF, each after the one above it: a string, or a
        secret if it holds passwords.

    Fails:
      When slapd refuses an entry. Those before it stay, and as the first is there
      then, a second run does not add the rest.

    Example:
      add(hosts[0], local.read(src = "printers.ldif").out.content)
    """
    env, secret_env = {}, {}
    if type(ldif) == "secret":
        secret_env["LDIF"] = ldif
    else:
        env["LDIF"] = ldif
    cmd.ensure(h, src = "openldap/scripts/ldap-add.sh", env = env, secret_env = secret_env, _become = True)

def account(hosts, dn, password):
    """Makes an account that an application binds as, or sets its password.

    It tries the password first, so a second run changes nothing.

    Args:
      hosts (list[host]): those of the directory; the first is written to, and the
        others get the change from it.
      dn (string): the DN of the account, which begins with cn=. The entry above it
        must be there.
      password (secret): its password. The directory keeps a hash.

    Fails:
      When the entry above it is missing.

    Example:
      account(hosts, "cn=app,ou=services,dc=example,dc=org", secret("env:APP_LDAP"))
    """
    cmd.ensure(hosts[0], src = "openldap/scripts/account.sh", args = [dn], secret_env = {"PW": password}, _become = True)

def in_sync(hosts, base):
    """Fails unless every host holds the last change of each of the others.

    With one host there is nothing to compare.

    Args:
      hosts (list[host]): those of the directory.
      base (string): its base DN.

    Fails:
      When they differ, or one does not answer: use it with retry().

    Example:
      retry(lambda: in_sync(hosts, "dc=example,dc=org"), attempts = 60, delay = "2s")
    """
    states = {h.name: cmd.query(h, src = "openldap/scripts/state.sh", args = [base], _become = True).out.stdout for h in hosts}
    if len(hosts) > 1 and ("" in states.values() or len({v: True for v in states.values()}) > 1):
        fail("openldap: the hosts differ: %s" % states)

def answers(h):
    """Fails unless slapd answers on a host.

    It asks on the local socket, as root: on Alpine only root and slapd reach it.

    Args:
      h (host): the host.

    Fails:
      When slapd does not answer: use it with retry().

    Example:
      retry(lambda: answers(h), attempts = 30, delay = "1s")
    """
    cmd.query(h, script = "ldapsearch -x -H ldapi:/// -b '' -s base >/dev/null", _become = True)
