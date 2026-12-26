"""OpenLDAP: slapd from the distribution's archive, serving ldaps:// with the
certificate given, and a tree of people, groups and service accounts.
Debian, RHEL-like and Alpine hosts, with the same configuration.

    directory(h, ldap_settings(...))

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
    required = ["grep", "head"],
    optional = ["debconf-set-selections", "debconf-show"],
    provides = provides(
        packages = ["epel-release", "ldap-utils", "openldap", "openldap-back-mdb", "openldap-clients", "openldap-servers", "slapd"],
        tools = ["ldapadd", "ldappasswd", "ldapsearch", "ldapwhoami"],
    ),
)

# the module's own service: the packages' differ, and stay off
SERVICE = "iam-openldap"

# others: the data of a directory made by the package, or by hand. run_dir and
# socket_dir: where ldapi:/// is, on each system.
LAYOUTS = {
    "debian": struct(
        packages = ["slapd", "ldap-utils"], etc = "/etc/ldap", user = "openldap", modules = "/usr/lib/ldap",
        data = "/var/lib/ldap/iam", others = ["/var/lib/ldap/data.mdb"], run_dir = "slapd", socket_dir = "",
    ),
    "redhat": struct(
        packages = ["openldap-servers", "openldap-clients"], etc = "/etc/openldap", user = "ldap", modules = "",
        data = "/var/lib/ldap/iam", others = ["/var/lib/ldap/data.mdb"], run_dir = "", socket_dir = "",
    ),
    "alpine": struct(
        packages = ["openldap", "openldap-back-mdb", "openldap-clients"], etc = "/etc/openldap", user = "ldap", modules = "/usr/lib/openldap",
        data = "/var/lib/openldap/iam", others = ["/var/lib/openldap/openldap-data/data.mdb"], run_dir = "", socket_dir = "/var/lib/openldap/run",
    ),
}

def base_of(domain):
    """The base DN of a DNS domain: example.org is dc=example,dc=org."""
    parts = domain.split(".")
    if not domain or "" in parts:
        fail("openldap: invalid domain %r" % domain)
    return ",".join(["dc=" + p for p in parts])

def ldap_settings(domain, admin_password, ca, cert, key, organization = "", tree = None, epel = False):
    """What a directory needs.

    domain: its DNS domain, which gives the base DN (base_of).
    admin_password: the password of cn=admin,BASE, a secret.
    ca, cert, key: the PEM of the CA, of the server's certificate (for the
      names clients use) and of its key, a secret.
    organization: the o of the base entry (default: the domain).
    tree: the entries to add once, as LDIF (a secret if it holds passwords),
      such as tree(...) makes; None adds nothing.
    epel: on RHEL-like hosts, enable the EPEL repository, which has the
      server; without it, a repository of the host must have it.
    """
    return struct(
        domain = domain, base = base_of(domain), admin_password = admin_password,
        ca = ca, cert = cert, key = key, organization = organization or domain, tree = tree, epel = epel,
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

def directory(h, s):
    """Installs slapd on h, with TLS and the tree of s."""
    p = platforms([h], sorted(LAYOUTS), "openldap")[h.name]
    f = LAYOUTS[p.family]
    for path in f.others:
        if file.stat(h, path = path, _become = True).out.exists:
            fail("openldap: %s has a directory that this module did not make, in %s: export it with slapcat, move it away, and give its entries as the tree" % (h.name, path.rpartition("/")[0]))
    system(h, p, s)
    tls = f.etc + "/tls"
    file.directory(h, path = tls, owner = "root", group = f.user, mode = "0750", _become = True)
    # as the user the package gives the parent to
    file.directory(h, path = f.data, mode = "0700", _become = f.user)
    if f.socket_dir:
        file.directory(h, path = f.socket_dir, mode = "0755", _become = f.user)
    changed = [
        file.content(h, path = tls + "/ca.crt", data = s.ca, mode = "0644", _become = True).changed,
        file.content(h, path = tls + "/server.crt", data = s.cert, mode = "0644", _become = True).changed,
        file.content(h, path = tls + "/server.key", secret_data = s.key, mode = "0640", group = f.user, _become = True).changed,
        file.content(h, path = f.etc + "/iam.conf", mode = "0640", group = f.user, _become = True, data = template.render(
            local.read(src = "openldap/templates/slapd.conf").out.content,
            schemas = ["core", "cosine", "inetorgperson", "nis"], etc = f.etc, modules = f.modules, tls = tls, base = s.base, data = f.data)).changed,
        # slapd opens its ports as root, and then changes to its user
        daemon(h, p, SERVICE, description = "OpenLDAP", command = "/usr/sbin/slapd", user = "root", run_dir = f.run_dir, nofile = 65536, confined = True,
               args = ["-d", "0", "-u", f.user, "-g", f.user, "-f", f.etc + "/iam.conf", "-h", "ldap:/// ldaps:/// ldapi:///"]),
    ]
    if p.family == "debian":
        # its package's own service, which has no configuration
        service.service(h, name = "slapd", state = "stopped", enabled = False, _become = True)
    running(h, p, SERVICE, restart = any(changed))
    retry(lambda: answers(h), attempts = 30, delay = "1s")
    dc = s.domain.split(".")[0]
    cmd.ensure(h, src = "openldap/scripts/ldap-base.sh", args = [s.base], secret_env = {"ADMIN": s.admin_password}, _become = True, env = {
        "BASE": "dn: %s\nobjectClass: top\nobjectClass: dcObject\nobjectClass: organization\no: %s\ndc: %s" % (s.base, s.organization, dc),
        "ENTRY": "dn: cn=admin,%s\nobjectClass: organizationalRole\nobjectClass: simpleSecurityObject\ncn: admin\nuserPassword: {SSHA}none" % s.base,
    })
    if s.tree != None:
        # a tree without passwords renders as plain text
        env, secret_env = {}, {}
        if type(s.tree) == "secret":
            secret_env["LDIF"] = s.tree
        else:
            env["LDIF"] = s.tree
        cmd.ensure(h, src = "openldap/scripts/ldap-add.sh", env = env, secret_env = secret_env, _become = True)

def answers(h):
    """Fails until slapd answers on its local socket, which only root and slapd
    reach on Alpine."""
    cmd.query(h, script = "ldapsearch -x -H ldapi:/// -b '' -s base >/dev/null", _become = True)
