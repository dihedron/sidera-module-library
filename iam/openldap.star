"""OpenLDAP: slapd from the distribution's archive, serving ldaps:// with the
certificate given, and a tree of people, groups and service accounts.
Debian and Ubuntu hosts.

    directory(h, ldap_settings(...))

Certificates and keys are given as their contents (keys as secrets), not as
paths: a module from Git reads the files of its own repository, not those of
the project that loads it.
"""

load("@op//cmd", "cmd")
load("@op//file", "file")
load("@op//pkg", "pkg")
load("@op//service", "service")

TOOLS = tools(
    required = ["apt-get", "debconf-set-selections", "grep", "head", "mktemp", "sleep", "ss", "systemctl"],
    provides = provides(packages = ["slapd", "ldap-utils"], tools = ["ldapadd", "ldapmodify", "ldapsearch"]),
)

TLS = "/etc/ldap/tls"

def base_of(domain):
    """The base DN of a DNS domain: example.org is dc=example,dc=org."""
    parts = domain.split(".")
    if not domain or "" in parts:
        fail("openldap: invalid domain %r" % domain)
    return ",".join(["dc=" + p for p in parts])

def ldap_settings(domain, admin_password, ca, cert, key, organization = "", tree = None):
    """What a directory needs.

    domain: its DNS domain, which gives the base DN (base_of).
    admin_password: the password of cn=admin,BASE, a secret.
    ca, cert, key: the PEM of the CA, of the server's certificate (for the
      names clients use) and of its key, a secret.
    organization: the o of the base entry (default: the domain).
    tree: the entries to add once, as LDIF (a secret if it holds passwords),
      such as tree(...) makes; None adds nothing.
    """
    return struct(
        domain = domain, base = base_of(domain), admin_password = admin_password,
        ca = ca, cert = cert, key = key, organization = organization or domain, tree = tree,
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

def directory(h, s):
    """Installs slapd on h, with TLS and the tree of s."""
    cmd.ensure(h, src = "iam/scripts/slapd.sh", args = [s.domain, s.organization], secret_env = {"ADMIN": s.admin_password}, _become = True)
    pkg.package(h, name = "ldap-utils", _become = True)
    file.directory(h, path = TLS, owner = "root", group = "openldap", mode = "0750", _become = True)
    file.content(h, path = TLS + "/ca.crt", data = s.ca, mode = "0644", _become = True)
    file.content(h, path = TLS + "/server.crt", data = s.cert, mode = "0644", _become = True)
    file.content(h, path = TLS + "/server.key", secret_data = s.key, mode = "0640", group = "openldap", _become = True)
    cmd.ensure(h, src = "iam/scripts/ldap-tls.sh", args = [TLS], _become = True)
    service.service(h, name = "slapd", state = "started", enabled = True, _become = True)
    if s.tree != None:
        # a tree without passwords renders as plain text
        env, secret_env = {}, {"ADMIN": s.admin_password}
        if type(s.tree) == "secret":
            secret_env["LDIF"] = s.tree
        else:
            env["LDIF"] = s.tree
        cmd.ensure(h, src = "iam/scripts/ldap-add.sh", args = [s.base], env = env, secret_env = secret_env, _become = True)
