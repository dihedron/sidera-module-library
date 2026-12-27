"""OpenLDAP: slapd from the distribution's archive, serving ldaps:// with the
certificate given, and a tree of people, groups and service accounts.
Debian, RHEL-like, Alpine, FreeBSD and OpenBSD hosts, with the same
configuration. One host, or two or three that replicate to each other and all
accept writes.

    directory(hosts, ldap_settings(...))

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

# the module's own service: the packages' differ, and stay off. The rc.d of a
# BSD takes no - in a name
SERVICE = "iam-openldap"

def service_of(p):
    """The name of the module's service on the platform p."""
    return SERVICE if p.kernel == "linux" else SERVICE.replace("-", "_")

# others: the data of a directory made by the package, or by hand. run_dir and
# socket_dir: where ldapi:/// is, on each system. overlays: the replication is
# a module to load; the BSDs have it built in.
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
    """The base DN of a DNS domain: example.org is dc=example,dc=org."""
    parts = domain.split(".")
    if not domain or "" in parts:
        fail("openldap: invalid domain %r" % domain)
    return ",".join(["dc=" + p for p in parts])

def ldap_settings(domain, admin_password, ca, certs, keys, replicator_password = None, organization = "", tree = None, epel = False):
    """What a directory needs.

    domain: its DNS domain, which gives the base DN (base_of).
    admin_password: the password of cn=admin,BASE, a secret.
    ca: the PEM of the CA that signed the hosts' certificates.
    certs, keys: by host name, the PEM of each host's certificate (for the
      names clients use, and its address if there are several hosts) and its
      key, a secret.
    replicator_password: the password of cn=replicator,BASE, a secret: the
      hosts read each other with it. Needed with several hosts.
    organization: the o of the base entry (default: the domain).
    tree: the entries to add once, as LDIF (a secret if it holds passwords),
      such as tree(...) makes; None adds nothing.
    epel: on RHEL-like hosts, enable the EPEL repository, which has the
      server; without it, a repository of the host must have it.
    """
    return struct(
        domain = domain, base = base_of(domain), admin_password = admin_password,
        ca = ca, certs = certs, keys = keys, replicator_password = replicator_password, organization = organization or domain, tree = tree, epel = epel,
    )

def tree(base, people = {}, groups = {}, services = {}, mail_domain = ""):
    """The LDIF of ou=people, ou=groups and ou=services under base, as a
    secret.

    people: uid -> password (a secret); each one an inetOrgPerson, with mail
      uid@mail_domain when mail_domain is set.
    groups: cn -> the uids of its members; each one a groupOfNames.
    services: cn -> password (a secret); each one a simpleSecurityObject, the
      accounts that applications bind as.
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
    return template.render("\n".join(lines), **data)

def system(h, p, s):
    """The packages of p's family, and what they call things: etc, user, data
    (the module's own, apart from the package's) and modules."""
    if p.family == "debian":
        cmd.ensure(h, src = "openldap/scripts/preseed.sh", _become = True)
    elif p.family == "redhat" and s.epel:
        pkg.package(h, name = "epel-release", _become = True)
    f = LAYOUTS[p.family]
    for i, name in enumerate(f.packages):
        pkg.package(h, name = name, update_cache = i == 0, _become = True)
    return f

def directory(hosts, s):
    """Installs slapd on hosts, with TLS and the tree of s; returns when every
    host holds the same entries. The order of hosts gives each its server ID:
    add a new host at the end."""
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
    retry(lambda: in_sync(hosts, s.base), attempts = 60, delay = "2s")

def base_id(h, p, s):
    """The entryUUID of the base entry in the module's own database on h, or
    "" if there is none yet."""
    f = LAYOUTS[p.family]
    if not file.stat(h, path = f.data + "/data.mdb", _become = True).out.exists:
        return ""
    return cmd.query(h, src = "openldap/scripts/base-id.sh", args = [f.etc + "/iam.conf", s.base], _become = True).out.stdout.strip()

def server(h, p, s, id, others):
    """The files and the service of one host, which replicates from others."""
    f = LAYOUTS[p.family]
    tls = f.etc + "/tls"
    file.directory(h, path = tls, owner = "root", group = f.user, mode = "0750", _become = True)
    # as the user the package gives the parent to
    file.directory(h, path = f.data, mode = "0700", _become = f.user)
    if f.socket_dir:
        file.directory(h, path = f.socket_dir, mode = "0755", _become = f.user)
    conf = template.render(
        local.read(src = "openldap/templates/slapd.conf").out.content,
        schemas = ["core", "cosine", "inetorgperson", "nis"], etc = f.etc, modules = f.modules, tls = tls, base = s.base, data = f.data,
        overlays = f.overlays, id = id, others = [o.address for o in others], replicator = s.replicator_password if others else "")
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
    """Adds the entries of ldif to the directory of h, if the first of them is
    not there."""
    env, secret_env = {}, {}
    if type(ldif) == "secret":
        secret_env["LDIF"] = ldif
    else:
        env["LDIF"] = ldif
    cmd.ensure(h, src = "openldap/scripts/ldap-add.sh", env = env, secret_env = secret_env, _become = True)

def account(hosts, dn, password):
    """An account that applications bind as, such as
    cn=app,ou=services,dc=example,dc=org, with its password, a secret: added if
    it is missing, and its password set if it is another. The entry above it
    must be there. hosts: those of the directory; the first one is written to."""
    cmd.ensure(hosts[0], src = "openldap/scripts/account.sh", args = [dn], secret_env = {"PW": password}, _become = True)

def in_sync(hosts, base):
    """Fails until every host holds the last change of each of the others."""
    states = {h.name: cmd.query(h, src = "openldap/scripts/state.sh", args = [base], _become = True).out.stdout for h in hosts}
    if len(hosts) > 1 and ("" in states.values() or len({v: True for v in states.values()}) > 1):
        fail("openldap: the hosts differ: %s" % states)

def answers(h):
    """Fails until slapd answers on its local socket, which only root and slapd
    reach on Alpine."""
    cmd.query(h, script = "ldapsearch -x -H ldapi:/// -b '' -s base >/dev/null", _become = True)
