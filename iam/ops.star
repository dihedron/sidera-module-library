"""Looks after what iam/install.star made: OpenLDAP, Keycloak and their database.

Each part has functions of its own in its module, and these call them: status(),
upgrade() and uninstall(). To take one host out and bring it back, use stop.star and
rejoin.star of the module of the software.
"""

load("//keycloak/ops.star", keycloak_status = "status", keycloak_uninstall = "uninstall", keycloak_upgrade = "upgrade")
load("//openldap/ops.star", ldap_status = "status", ldap_uninstall = "uninstall", ldap_upgrade = "upgrade")
load("//patroni/ops.star", patroni_status = "status", patroni_uninstall = "uninstall", patroni_upgrade = "upgrade")

REQUIRES = requires(sidera = "[0.18.0,)")

# The PostgreSQL cluster that iam/install.star makes.
DB = struct(scope = "pg", pg_major = "17")

def status(lhs, khs, dbs, domain):
    """Tells how each part is. It needs no password, and changes nothing.

    Args:
      lhs (list[host]): the hosts of the directory; empty leaves it out.
      khs (list[host]): the hosts of Keycloak; empty leaves it out.
      dbs (list[host]): the hosts of its PostgreSQL cluster; empty leaves it out.
      domain (string): the DNS domain of the directory.

    Returns:
      dict: "ldap", "db" and "keycloak", each what status() of its module gives; a text
        with the error for a part that cannot tell.

    Example:
      log.info(str(status(lhs, khs, dbs, "example.org")))
    """
    out = {}
    for name, hosts, ask in [
        ("ldap", lhs, lambda: ldap_status(lhs, domain)),
        ("db", dbs, lambda: patroni_status(dbs, DB)),
        ("keycloak", khs, lambda: keycloak_status(khs)),
    ]:
        if hosts:
            r = attempt(ask)
            out[name] = r.value if r.ok else str(r.error)
    return out

def upgrade(lhs, khs, dbs, domain, version, sha256 = "", backup_taken = False):
    """Moves each part to newer versions: Keycloak, the directory, the database.

    Each one goes a host at a time, as its module does it, and is whole again before
    the next begins; a new minor release of Keycloak stops all of its members. A run
    that broke off goes on where it was.

    Args:
      lhs (list[host]): the hosts of the directory; empty leaves it out.
      khs (list[host]): the hosts of Keycloak; empty leaves it out.
      dbs (list[host]): the hosts of its PostgreSQL cluster; empty leaves it out.
      domain (string): the DNS domain of the directory.
      version (string): the release of Keycloak to have. The others get the newest
        packages of their repositories.
      sha256 (string): the hash of its archive; empty for one that the module knows.
      backup_taken (bool): say that there is a backup of Keycloak's database, which a
        new minor release needs.

    Returns:
      dict: "keycloak", "ldap" and "db", each what upgrade() of its module gives.

    Fails:
      As upgrade() of each module. Keycloak is the first, so that nothing has changed
      when it is refused.

    Example:
      upgrade(lhs, khs, dbs, "example.org", "26.8.4")
    """
    out = {}
    if khs:
        out["keycloak"] = keycloak_upgrade(khs, version, sha256 = sha256, backup_taken = backup_taken)
    if lhs:
        out["ldap"] = ldap_upgrade(lhs, domain)
    if dbs:
        out["db"] = patroni_upgrade(dbs, DB)
    return out

def uninstall(lhs, khs, dbs, domain, data = False, confirm = ""):
    """Removes Keycloak, its PostgreSQL cluster with etcd, and the directory.

    The data, the settings and the certificates stay, so that iam() makes the same
    service of them again; with data they go too, for good.

    Args:
      lhs (list[host]): the hosts of the directory; empty leaves it as it is.
      khs (list[host]): the hosts of Keycloak; empty leaves it as it is.
      dbs (list[host]): the hosts of its PostgreSQL cluster; empty leaves it as it is.
      domain (string): the DNS domain of the directory, for confirm.
      data (bool): delete the people, the databases, the settings, the certificates and
        the keys too.
      confirm (string): with data, the domain.

    Fails:
      Before anything changes: with data, when confirm is not the domain. Later: as
      uninstall() of each module.

    Example:
      uninstall(lhs, khs, dbs, "example.org")
    """
    if data and confirm != domain:
        fail("iam: this deletes the people and the logins of %s for good: give confirm = %r" % (domain, domain))
    # what needs another part goes before it
    if khs:
        keycloak_uninstall(khs, data = data, confirm = "keycloak")
    if dbs:
        patroni_uninstall(dbs, DB, etcd_hosts = dbs, data = data, confirm = DB.scope)
    if lhs:
        ldap_uninstall(lhs, domain, data = data, confirm = domain)
