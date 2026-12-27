"""Installs Keycloak on one host, or as a cluster on a PostgreSQL database.

Keycloak comes from its release archive and serves https only, with certificates
that it makes or is given. The hosts run Ubuntu, Debian from 13 on, a RHEL-like system,
Alpine, FreeBSD or OpenBSD: Keycloak needs Java 21, which Debian 12 lacks.

  s = keycloak(hosts, keycloak_settings("https://id.example.org:8443"))
  federation(hosts, s, "acme", urls = ["ldaps://ldap1.example.org"], ...)

The database is Keycloak's embedded one unless db_url names a PostgreSQL one, such
as a Patroni cluster of this library. Certificates and keys are given as their
contents (keys as secrets), not as paths: a module from Git reads the files of its
own repository, not those of the project that loads it.
"""

load("@op//cmd", "cmd")
load("@op//file", "file")
load("@op//pkg", "pkg")
load("@op//service", "service")
load("@op//user", "user")
load("//certs/certs.star", "authority", "certificate", "password", "same_authority")
load("//platform/platform.star", "daemon", "numbers", "places", "platforms", "running")

REQUIRES = requires(sidera = "[0.18.0,)")

TOOLS = tools(
    required = ["grep"],
    provides = provides(packages = ["curl", "java-21-openjdk-headless", "jdk*", "openjdk-21-jre-headless", "openjdk21-jre", "openjdk21-jre-headless", "jq", "tar"], tools = ["curl", "jq", "tar"]),
)

# The release that the courses install, unless told otherwise.
VERSION = "26.8.4"
# The SHA-256 of keycloak-VERSION.tar.gz, for the releases that the module knows.
SHA256 = {
    "26.7.5": "87d680d13cf4600d232ca0433a2553c57ebf03e56f7718fc0d03a1a8705497c8",
    "26.8.3": "93c1f35fe34d210332c54f16ce7feb6e01b4da456baa5d6700d18125b98e2641",
    "26.8.4": "2668ac3b86df262d3ee1356ab90610606d2648ef7f0cce7b718d62be52e9f9cd",
}

# Where Keycloak is, with its embedded database if it uses that.
HOME = "/opt/keycloak"
# Where a host keeps the certificates and the settings of Keycloak.
ETC = "/etc/keycloak"
# Where a host keeps the archives it downloaded.
CACHE = "/var/cache/keycloak"
# The package of Java 21 in each family.
JAVA = {"debian": "openjdk-21-jre-headless", "redhat": "java-21-openjdk-headless", "alpine": "openjdk21-jre-headless", "freebsd": "openjdk21-jre", "openbsd": "jdk%21"}

# Where Java is, when it is not on the PATH.
JAVA_PATH = {"openbsd": "/usr/local/jdk-21/bin/java"}

# Where an upgrade that runs, or broke off, has the release before.
OLD = HOME + ".old"

def known_hash(version):
    """Gives the hash of the archive of a release that the module knows.

    Args:
      version (string): the release.

    Returns:
      string: the SHA-256 of keycloak-VERSION.tar.gz.

    Fails:
      When it is not in the table SHA256.

    Example:
      known_hash("26.8.4")
    """
    if version not in SHA256:
        fail("keycloak: no hash is known for keycloak-%s.tar.gz: give its sha256" % version)
    return SHA256[version]

def keycloak_settings(
        hostname,
        version = VERSION,
        sha256 = "",
        admin_password = None,
        certs = {},
        keys = {},
        ca = "",
        realms = {},
        port = 8443,
        heap = "768m",
        db_url = "",
        db_username = "",
        db_password = None,
        reimport = False,
        name = "keycloak",
        secrets = "secrets"):
    """Collects what Keycloak needs, for keycloak().

    Args:
      hostname (string): the URL that clients reach it at, such as
        "https://id.example.org"; of a cluster, that of the load balancer before it.
      version (string): the release. All the members have the same, and one that is
        installed stays: upgrade() of ops.star replaces it.
      sha256 (string): the hash of its archive, keycloak-VERSION.tar.gz; empty for a
        release of the table SHA256.
      admin_password (optional[secret]): the password of admin, the administrator that
        Keycloak makes at the first start. A later change of it here does not change it
        there. None: keycloak() makes it, in secrets/keycloak-NAME/admin.password.
      certs (map[string, string]): by the name of the host, the PEM of each one's
        certificate, for the name in hostname. Empty: keycloak() makes a CA, the
        certificates and the keys. A certificate is for the name in hostname, and for
        the name and the address of its host.
      keys (map[string, secret]): with certs: by the name of the host, the key of each.
      ca (string): the PEM of the CAs that Keycloak trusts when it connects to others,
        such as an LDAP directory.
      realms (map[string, any]): by name, the JSON export of each realm: a string, or a
        secret if it holds any. Keycloak imports a realm when it starts, and only one
        that is not there yet.
      port (int): the port of https.
      heap (string): the most memory of Java's heap, such as "768m".
      db_url (string): a PostgreSQL database, as a jdbc:postgresql: URL. A cluster
        needs one. Empty means the embedded one.
      db_username (string): the user of db_url.
      db_password (secret): the password of that user; needed with db_url.
      reimport (bool): with the embedded database, wipe it when the realms or the
        settings change, so that the realms are imported again. This deletes every
        change made in Keycloak since, users included.
      name (string): the name of the installation, for the files that it makes.
      secrets (string): the directory of the project for them.

    Returns:
      struct: the settings, with a field for each argument.

    Fails:
      When db_url is not of PostgreSQL, reimport comes with a db_url, or the hash of
      the release is not known.

    Example:
      s = keycloak_settings("https://id.example.org:8443", heap = "2g")
    """
    if db_url and not db_url.startswith("jdbc:postgresql://"):
        fail("keycloak: db_url %r: want jdbc:postgresql://" % db_url)
    if reimport and db_url:
        fail("keycloak: reimport wipes the embedded database only")
    return struct(
        version = version, sha256 = sha256 or known_hash(version), admin_password = admin_password, certs = certs, keys = keys,
        hostname = hostname, ca = ca, realms = realms, port = port, heap = heap,
        db_url = db_url, db_username = db_username, db_password = db_password, reimport = reimport,
        name = name, secrets = secrets,
    )

def environment(s):
    """Makes the environment file of the service, which holds its passwords.

    Args:
      s (struct): what keycloak_settings() returned.

    Returns:
      secret: the text of the file.

    Fails:
      When there is a db_url without a db_password.

    Example:
      file.content(h, path = "/etc/keycloak/keycloak.env", secret_data = environment(s), mode = "0600")
    """
    lines = ["KC_BOOTSTRAP_ADMIN_USERNAME=admin", "KC_BOOTSTRAP_ADMIN_PASSWORD={{.admin}}"]
    data = {"admin": s.admin_password}
    if s.db_url:
        lines += ["KC_DB=postgres", "KC_DB_URL=" + s.db_url, "KC_DB_USERNAME=" + s.db_username, "KC_DB_PASSWORD={{.db}}"]
        if s.db_password == None:
            fail("keycloak: db_url without db_password")
        data["db"] = s.db_password
    else:
        lines.append("KC_DB=dev-file")
    return template.render("\n".join(lines) + "\n", **data)

def keycloak(hosts, s):
    """Installs and starts Keycloak, or brings it to its settings.

    The first host makes the tables of the database and the realms. A change restarts
    one host after another, so the clients of a cluster go on with the others. A
    second run changes nothing. The release in place stays: upgrade() of ops.star
    replaces it.

    Args:
      hosts (list[host]): one host, or the members of a cluster.
      s (struct): what keycloak_settings() returned.

    Returns:
      optional[struct]: the settings with the password of admin, for federation(). None
        in a simulation of a new host, which ends before what needs the program.

    Fails:
      Before anything changes: without hosts, for several without a db_url, a host
      without a certificate or a key when some are given, a system without Java 21, an
      OpenBSD host without the file sets of X11, a host with a newer release or members
      with different ones, an upgrade that broke off, or a host with another CA or admin
      password than those that the project keeps. Later: when a host is not ready within three
      minutes, or a member cannot reach the ports of another.

    Example:
      keycloak(hosts, s)
    """
    if not hosts:
        fail("keycloak: no hosts")
    if len(hosts) > 1 and not s.db_url:
        fail("keycloak: a cluster needs a PostgreSQL database: db_url")
    for h in hosts if s.certs or s.keys else []:
        if h.name not in s.certs or h.name not in s.keys:
            fail("keycloak: no certificate or key for %s" % h.name)
    ps = platforms(hosts, sorted(JAVA), "keycloak")
    for h in hosts:
        if ps[h.name].os_id == "debian" and ps[h.name].version == "12":
            fail("keycloak: %s runs Debian 12, which has no Java 21" % h.name)
        if ps[h.name].family == "openbsd" and not file.stat(h, path = "/usr/X11R6/lib").out.exists:
            fail("keycloak: %s has no X11 libraries, which OpenBSD's Java needs: install its file sets xbase, xfont, xserv and xshare" % h.name)
    agreed(hosts, s.version)
    s, own = own_secrets(hosts, s)
    join([spawn(install, h, ps[h.name], s) for h in hosts])
    new = [h.name for h in hosts if not installed(h)]
    # one after another: the first makes the database's tables and the realms,
    # and clients go on with the others
    for h in hosts:
        if h.name not in new:
            server(h, ps[h.name], s, len(hosts) > 1, own)
    if new:
        # only in a simulation, which installs nothing
        log.info("keycloak: new on %s: the rest needs the program, which a simulation does not install" % ", ".join(new))
        return None
    for h in hosts:
        for o in hosts:
            if o.name != h.name:
                reaches(h, o)
    return s

def installed(h):
    """Tells which release of Keycloak a host has.

    Args:
      h (host): the host.

    Returns:
      string: the release, such as "26.8.4"; empty if it has none.

    Example:
      have = installed(hosts[0])
    """
    return cmd.query(h, src = "keycloak/scripts/version.sh").out.stdout.strip()

def agreed(hosts, version):
    """Refuses a release that the hosts could not have together.

    A newer one changes the tables of the database, and the others may not read them
    any more. It changes nothing.

    Args:
      hosts (list[host]): one host, or the members of a cluster.
      version (string): the release that the settings name.

    Fails:
      When an upgrade broke off on a host, a host has a newer release, or a member that
      has none would get another one than the others.

    Example:
      agreed(hosts, "26.8.4")
    """
    for h in hosts:
        if file.stat(h, path = OLD, _become = True).out.exists:
            fail("keycloak: an upgrade broke off on %s: run upgrade.star again" % h.name)
    have = {h.name: installed(h) for h in hosts}
    found = sorted({v: True for v in have.values() if v}, key = numbers)
    if found and numbers(found[-1]) > numbers(version):
        fail("keycloak: %s is older than what is installed: %s" % (version, have))
    if found and found != [version]:
        if "" in have.values():
            fail("keycloak: a new member needs the release of the others: %s: give it as the version, or upgrade first" % have)
        log.warn("keycloak: the hosts keep the release they have, %s: upgrade.star installs %s" % (", ".join(found), version))

def own_secrets(hosts, s):
    """Keeps in the project what the settings leave to Keycloak.

    That is a CA, and the password of the administrator. It changes no host.

    Args:
      hosts (list[host]): those of keycloak().
      s (struct): what keycloak_settings() returned.

    Returns:
      tuple: the settings with the password, which is made if none is given; and the
        CA, as authority() of the module certs gives it, or None if certificates are
        given.

    Fails:
      When a host has a certificate of another CA than the one in the project, or
      was made with another password than the one that is made here.

    Example:
      s, own = own_secrets(hosts, s)
    """
    own = None if s.certs else authority(s.secrets, "keycloak-" + s.name)
    if own:
        for h in hosts:
            if file.stat(h, path = ETC + "/tls.crt", _become = True).out.exists and not file.stat(h, path = ETC + "/tls-ca.crt", _become = True).out.exists:
                fail("keycloak: %s has a certificate that was given: go on giving them" % h.name)
        same_authority(hosts, ETC + "/tls-ca.crt", own)
    if s.admin_password:
        return s, own
    # the password has the directory also when the certificates are given; None in a
    # simulation that would make it: any text will do there
    made = password(own or struct(dir = "%s/keycloak-%s" % (s.secrets, s.name)), "admin.password")
    for h in hosts if made else []:
        cmd.ensure(h, src = "keycloak/scripts/password.sh", args = [ETC + "/keycloak.env"], secret_env = {"PW": made}, _become = True)
    fields = {f: getattr(s, f) for f in dir(s)}
    fields.update(admin_password = made or "not made yet")
    return struct(**fields), own

def install(h, p, s):
    """Installs Java and the release of Keycloak on one host.

    Args:
      h (host): the host.
      p (struct): its platform, from platforms().
      s (struct): what keycloak_settings() returned.

    Fails:
      When the archive has another hash, or cannot be downloaded.

    Example:
      install(h, ps[h.name], s)
    """
    pkg.package(h, name = JAVA[p.family], update_cache = True, _become = True)
    for name in ["curl", "tar"] if p.kernel == "linux" else ["curl"]:
        pkg.package(h, name = name, _become = True)
    # The user that Keycloak runs as; nobody logs in as it.
    places(h, p, ["/opt"])
    user.group(h, name = "keycloak", system = True, _become = True)
    user.user(h, name = "keycloak", group = "keycloak", system = True, home = HOME, shell = p.nologin, create_home = False, _become = True)
    if cmd.query(h, script = "id keycloak", ok_codes = [0, 1]).out.exit_code:
        return  # simulate: nothing can be unpacked as an account that is not there
    file.directory(h, path = HOME, owner = "keycloak", group = "keycloak", mode = "0755", _become = True)
    # another release stays, and needs no archive of this one
    if installed(h) in ["", s.version]:
        # unpacked as keycloak: its build at start writes into its home
        file.unpack(h, host_src = archive(h, s.version, s.sha256), dest = HOME, creates = HOME + "/bin/kc.sh", strip = 1, _become = "keycloak")

def archive(h, version, sha256):
    """Downloads the archive of a release to a host, and checks it.

    Args:
      h (host): the host.
      version (string): the release.
      sha256 (string): the hash of the archive.

    Returns:
      path: where it is on the host.

    Fails:
      When the archive has another hash, or cannot be downloaded.

    Example:
      path = archive(h, "26.8.4", known_hash("26.8.4"))
    """
    file.directory(h, path = CACHE, mode = "0755", _become = True)
    dest = "%s/keycloak-%s.tar.gz" % (CACHE, version)
    file.download(h, url = "https://github.com/keycloak/keycloak/releases/download/%s/keycloak-%s.tar.gz" % (version, version),
                  sha256 = sha256, dest = dest, mode = "0644", _become = True)
    return dest

def names_of(hostname):
    """Tells what a certificate must be for, so that clients accept a URL.

    Args:
      hostname (string): the URL, such as "https://id.example.org:8443".

    Returns:
      tuple: a list with its DNS name and an empty one, or an empty one and a list
        with its address.

    Example:
      names, addresses = names_of("https://10.0.0.1:8443")   # [], ["10.0.0.1"]
    """
    at = hostname.split("//")[-1].split("/")[0]
    if at.startswith("["):
        return [], [at[1:].split("]")[0]]
    at = at.split(":")[0]
    return ([], [at]) if at.replace(".", "").isdigit() else ([at], [])

def server(h, p, s, clustered, own = None):
    """Writes the files and the service of one host, and waits until it is ready.

    Args:
      h (host): the host.
      p (struct): its platform, from platforms().
      s (struct): what keycloak_settings() returned.
      clustered (bool): whether it is a member of a cluster.
      own (optional[struct]): the CA that makes the certificates, from own_secrets();
        None when they are given.

    Fails:
      When it is not ready within three minutes.

    Example:
      server(h, ps[h.name], s, clustered = False)
    """
    file.directory(h, path = ETC, owner = "root", group = "keycloak", mode = "0750", _become = True)
    for d in [HOME + "/data", HOME + "/data/import"]:
        file.directory(h, path = d, mode = "0750", _become = "keycloak")
    # Each step below notes whether it changed something, as only a restart brings it
    # in.
    if own:
        names, addresses = names_of(s.hostname)
        cert = certificate(h, own, ETC + "/tls.key", "keycloak", "keycloak", "0600", [h.address] + [a for a in addresses if a != h.address], names = [n for n in names if n != h.name])
        file.content(h, path = ETC + "/tls-ca.crt", data = own.pem, mode = "0644", _become = True)
        tls = []
    else:
        cert = s.certs[h.name]
        tls = [file.content(h, path = ETC + "/tls.key", secret_data = s.keys[h.name], mode = "0600", owner = "keycloak", _become = True).changed]
    tls.append(file.content(h, path = ETC + "/tls.crt", data = cert, mode = "0644", _become = True).changed)
    if s.ca:
        tls.append(file.content(h, path = ETC + "/ca.crt", data = s.ca, mode = "0644", _become = True).changed)
    changed = False
    for name in sorted(s.realms):
        r = s.realms[name]
        path = "%s/data/import/%s.json" % (HOME, name)
        if type(r) == "secret":
            c = file.content(h, path = path, secret_data = r, mode = "0600", _become = "keycloak")
        else:
            c = file.content(h, path = path, data = r, mode = "0600", _become = "keycloak")
        changed = changed or c.changed
    env = file.content(h, path = ETC + "/keycloak.env", secret_data = environment(s), _become = True,
                       # OpenBSD's service reads it as its user, the others' as root
                       **(dict(mode = "0640", group = "keycloak") if p.family == "openbsd" else dict(mode = "0600")))
    # What a restart compares: these are the command line of the service.
    args = ["start", "--import-realm", "--hostname=" + s.hostname, "--https-port=%d" % s.port, "--http-enabled=false", "--health-enabled=true",
            "--https-certificate-file=" + ETC + "/tls.crt", "--https-certificate-key-file=" + ETC + "/tls.key"]
    if s.ca:
        args.append("--truststore-paths=" + ETC + "/ca.crt")
    if clustered:
        # the members find each other in the database, which also holds the
        # certificates they make for the traffic between them
        args += ["--cache=ispn", "--cache-stack=jdbc-ping", "--cache-embedded-mtls-enabled=true", "--cache-embedded-network-bind-address=" + h.address]
    else:
        args.append("--cache=local")
    unit = daemon(h, p, "keycloak", description = "Keycloak", command = HOME + "/bin/kc.sh", args = args, user = "keycloak",
                  env_file = ETC + "/keycloak.env", env = dict({"JAVA_OPTS_KC_HEAP": "-Xmx" + s.heap}, **({"JAVA": JAVA_PATH[p.family]} if p.family in JAVA_PATH else {})),
                  process = "(/bin/sh %s/bin/kc.sh|%s) .*" % (HOME, JAVA_PATH[p.family]) if p.family in JAVA_PATH else "")
    # The embedded database goes only when it was asked for, and with Keycloak stopped.
    if s.reimport and (changed or env.changed or unit):
        service.service(h, name = "keycloak", state = "stopped", daemon_reload = p.init == "systemd", _become = True)
        file.absent(h, path = HOME + "/data/h2", recurse = True, _become = True)
    # a restart imports a realm that is new; one that exists stays as it is
    running(h, p, "keycloak", restart = changed or any(tls) or env.changed or unit)
    retry(lambda: ready(h), attempts = 90, delay = "2s")

def ready(h):
    """Fails unless the server of a host says that it is ready.

    It asks on the management port, from the host itself.

    Args:
      h (host): the host.

    Fails:
      When it does not answer, or is not ready: use it with retry().

    Example:
      retry(lambda: ready(h), attempts = 90, delay = "2s")
    """
    cmd.query(h, script = "curl -fsk https://127.0.0.1:9000/health/ready | grep -q UP")

def reaches(h, other):
    """Fails unless a member can connect to the cluster's ports on another.

    Without them each member would go on alone, answer from old data, and say
    nothing.

    Args:
      h (host): the member that connects.
      other (host): the one that it connects to.

    Fails:
      When something between them, such as a firewall, blocks a port; the error names
      it.

    Example:
      reaches(hosts[0], hosts[1])
    """
    for port in ["7800", "57800"]:  # the traffic, and who is still there
        cmd.query(h, src = "keycloak/scripts/reaches.sh", args = [other.address, port])

def federation(hosts, s, realm, urls, users, bind_dn, bind_password, name = "ldap"):
    """Lets the people of an LDAP directory log in to a realm of Keycloak.

    It makes the realm if it is missing, and in it the federation. It compares first:
    a second run changes nothing, and a new URL or password is applied. Keycloak only
    reads the directory. What this function does not set, such as the mappers, stays
    as it is in Keycloak.

    Args:
      hosts (list[host]): those of keycloak(), which runs already.
      s (optional[struct]): what keycloak() returned. With None, in a simulation of a
        new Keycloak, it does nothing.
      realm (string): the name of the realm.
      urls (list[string]): the ldaps:// URL of each server of the directory; Keycloak
        uses the first that answers. A CA in the ca of s must have signed their
        certificates.
      users (string): the DN above the people, such as
        "ou=people,dc=example,dc=org".
      bind_dn (string): the account that Keycloak reads with.
      bind_password (secret): the password of that account.
      name (string): the name of the federation in Keycloak.

    Fails:
      When a URL is not of ldaps://, Keycloak refuses the password of admin, or, after
      the change, Keycloak cannot log in to the directory.

    Example:
      federation(
          hosts,
          s,
          "acme",
          urls = ["ldaps://ldap1.example.org"],
          users = "ou=people,dc=example,dc=org",
          bind_dn = "cn=keycloak,ou=services,dc=example,dc=org",
          bind_password = secret("env:KC_LDAP"),
      )
    """
    for u in urls:
        if not u.startswith("ldaps://"):
            fail("keycloak: federation: %r: want ldaps://" % u)
    if s == None:
        return
    if s.admin_password == None:
        fail("keycloak: federation: no admin password: give the settings that keycloak() returned")
    config = {
        "enabled": "true", "vendor": "other", "editMode": "READ_ONLY", "importEnabled": "true",
        "connectionUrl": " ".join(urls), "useTruststoreSpi": "always", "connectionTimeout": "5000", "readTimeout": "10000",
        "usersDn": users, "bindDn": bind_dn, "authType": "simple", "searchScope": "1",
        "usernameLDAPAttribute": "uid", "rdnLDAPAttribute": "uid", "uuidLDAPAttribute": "entryUUID", "userObjectClasses": "inetOrgPerson",
    }
    h = hosts[0]
    pkg.package(h, name = "jq", _become = True)
    # Through the administration API of Keycloak, from the host itself: the password of
    # admin does not leave it.
    cmd.ensure(h, src = "keycloak/scripts/federation.sh", args = ["https://127.0.0.1:%d" % s.port, realm, name],
               env = {"CONFIG": json.encode({k: [v] for k, v in config.items()})}, secret_env = {"ADMIN": s.admin_password, "BIND": bind_password})
