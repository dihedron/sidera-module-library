"""Makes a Kafka cluster of three or five members, over mutual TLS.

Each host is a broker and a controller, in KRaft mode: there is no ZooKeeper. The
hosts run Debian, Ubuntu, a RHEL-like system, Alpine or FreeBSD, in any mix.

  cluster(hosts, settings(ca, certs, keys, cluster_id, version, sha256))
  topic(hosts[0], "orders", partitions = 6)

Certificates and keys are given as their contents (keys as secrets), not as
paths: a module from Git reads the files of its own repository, not those of
the project that loads it.
"""

load("@op//cmd", "cmd")
load("@op//file", "file")
load("@op//local", "local")
load("@op//pkg", "pkg")
load("@op//service", "service")
load("@op//user", "user")
load("//platform/platform.star", "bash_scripts", "daemon", "places", "platforms", "running")

REQUIRES = requires(sidera = "[0.13.0,)")

TOOLS = tools(
    required = ["grep"],
    provides = provides(
        packages = ["bash", "curl", "gcompat", "java-21-openjdk-headless", "openjdk-17-jre-headless", "openjdk-21-jre-headless", "openjdk21-jre", "openjdk21-jre-headless", "tar"],
        tools = ["bash", "curl", "kafka-cluster.sh", "kafka-metadata-quorum.sh", "kafka-storage.sh", "kafka-topics.sh", "tar"],
    ),
)

# Where Kafka is: a link to the directory of the release in use.
HOME = "/opt/kafka"
# Where a member keeps its configuration, its certificate and its key.
ETC = "/etc/kafka"
# Where a member keeps its records, and the metadata of the cluster.
DATA = "/var/lib/kafka"
# Where a host keeps the archives it downloaded, so that it does so once.
CACHE = "/var/cache/kafka"

# The packages of each family: Java, and what Kafka's scripts and native libraries
# need. That is bash, and on Alpine the names that glibc has for the C library.
# FreeBSD has a tar of its own.
PACKAGES = {
    "debian": ["openjdk-21-jre-headless"],
    "redhat": ["java-21-openjdk-headless"],
    "alpine": ["openjdk21-jre-headless", "bash", "gcompat"],
    "freebsd": ["openjdk21-jre", "bash"],
}

# The characters that the ID of a cluster may have.
UUID = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_"

def settings(
        ca,
        certs,
        keys,
        cluster_id,
        version,
        sha256,
        scala = "2.13",
        mirror = "https://downloads.apache.org/kafka",
        port = 9092,
        controller_port = 9093,
        heap = "1g",
        retention_hours = 168):
    """Collects what a cluster needs, for cluster().

    Whoever has a certificate of the CA can read, write and administer everything:
    give Kafka a CA of its own.

    Args:
      ca (string): the PEM of the CA that signs the certificates of the members and
        of the clients.
      certs (map[string, string]): by the name of the host, the PEM of each member's
        certificate: for its address and 127.0.0.1, as a server and as a client.
      keys (map[string, secret]): by the name of the host, the key of each, in PKCS#8:
        its file begins with BEGIN PRIVATE KEY.
      cluster_id (string): the ID of the cluster, 16 random bytes in base64 for URLs.
        Make it once, and keep it, with kafka-storage.sh random-uuid or with
        head -c 16 /dev/urandom | base64 | tr +/ -_ | tr -d =
      version (string): the release, such as "4.4.0".
      sha256 (string): the hash of its archive, kafka_SCALA-VERSION.tgz. Apache
        publishes the SHA-512 only: check the archive with that, then take this.
      scala (string): the version of Scala in the name of the archive.
      mirror (string): the address that has VERSION/kafka_SCALA-VERSION.tgz. The
        default keeps recent releases only; https://archive.apache.org/dist/kafka
        has them all.
      port (int): the port of the brokers, for the clients.
      controller_port (int): the port of the controllers, for the members.
      heap (string): the most memory of Java's heap, such as "1g".
      retention_hours (int): how long a topic keeps its records, unless it says
        otherwise.

    Returns:
      struct: the settings, with a field for each argument.

    Fails:
      When cluster_id has not the right form.

    Example:
      s = settings(
          ca = read("ca.crt"),
          certs = {h.name: read(h.name + ".crt") for h in hosts},
          keys = {h.name: secret("file:pki/%s.key" % h.name) for h in hosts},
          cluster_id = "MkU3OEVBNTcwNTJENDM2Qg",
          version = "4.4.0",
          sha256 = "5d46df16e8dbd228fed83c3e6fc4306916cf3d9156184a7fc2462e9ad9711a7d",
      )
    """
    if len(cluster_id) != 22 or [c for c in cluster_id.elems() if c not in UUID]:
        fail("kafka: cluster_id %r: want 22 letters, digits, - and _ (16 bytes in base64)" % cluster_id)
    return struct(
        ca = ca, certs = certs, keys = keys, cluster_id = cluster_id, version = version, sha256 = sha256,
        scala = scala, mirror = mirror, port = port, controller_port = controller_port, heap = heap,
        retention_hours = retention_hours,
    )

def cluster(hosts, s):
    """Makes the cluster, or brings it to its settings.

    On a new cluster the members start together, as each waits for the majority. A
    later change, such as a new certificate or release, restarts one member after
    another, each once the cluster is whole again, so clients go on. A second run
    changes nothing.

    Args:
      hosts (list[host]): the members: 3 or 5, always in the same order. The order
        gives them their node IDs, from 1, and a member whose ID changed does not
        start.
      s (struct): what settings() returned.

    Returns:
      string: the name of the active controller, once every member is in the majority
        and serves, and no partition lacks a replica.

    Fails:
      Before anything changes: for another number of hosts, a host without a
      certificate or a key, or a system that is not supported. Later: when the
      archive has another hash, a storage belongs to another cluster, or the cluster
      is not whole within three minutes; no other member is restarted then.

    Example:
      active = cluster(hosts, settings(ca, certs, keys, cluster_id, "4.4.0", sha256))
    """
    if len(hosts) not in [3, 5]:
        fail("kafka: %d hosts: a cluster has 3 or 5" % len(hosts))
    for h in hosts:
        if h.name not in s.certs or h.name not in s.keys:
            fail("kafka: no certificate or key for %s" % h.name)
    ps = platforms(hosts, sorted(PACKAGES), "kafka")
    whole = lambda: ready(hosts, s.port)
    # All the members at once: this installs and configures, and starts nothing.
    changed = join([spawn(member, s, hosts, i, ps[h.name]) for i, h in enumerate(hosts)])

    # the members start together: each waits for the quorum
    started = join([spawn(lambda h: running(h, ps[h.name], "kafka"), h) for h in hosts])
    active = retry(whole, attempts = 60, delay = "3s")
    # One that ran before still has the old settings. One member at a time: a partition
    # keeps its other replicas.
    for h, c, new in zip(hosts, changed, started):
        if c and not new:
            service.restart(h, name = "kafka", _become = True)
            active = retry(whole, attempts = 60, delay = "3s")
    return active

def member(s, hosts, i, p):
    """Installs Java and Kafka on one member, with its settings and its service.

    It starts nothing: cluster() does, when all the members are ready.

    Args:
      s (struct): what settings() returned.
      hosts (list[host]): all the members, which each one has to know.
      i (int): the place of this one in hosts, from 0; its node ID is one more.
      p (struct): its platform, from platforms().

    Returns:
      bool: whether something changed that only a restart brings in.

    Fails:
      When the archive has another hash, or the storage belongs to another cluster.

    Example:
      changed = member(s, hosts, 0, ps[hosts[0].name])
    """
    h = hosts[i]
    packages = PACKAGES[p.family]
    if p.os_id == "debian" and p.version == "12":
        packages = ["openjdk-17-jre-headless"]  # it has no Java 21
    for n, name in enumerate(packages + (["curl", "tar"] if p.kernel == "linux" else ["curl"])):
        pkg.package(h, name = name, update_cache = n == 0, _become = True)
    # The user that Kafka runs as; nobody logs in as it.
    places(h, p, ["/opt", "/var/lib"])
    user.group(h, name = "kafka", system = True, _become = True)
    user.user(h, name = "kafka", group = "kafka", system = True, home = DATA, shell = p.nologin, create_home = False, _become = True)

    # The release, in a directory of its own in /opt. The one before stays there.
    name = "kafka_%s-%s" % (s.scala, s.version)
    archive = "%s/%s.tgz" % (CACHE, name)
    dest = "/opt/" + name
    file.directory(h, path = CACHE, mode = "0755", _become = True)
    file.download(h, url = "%s/%s/%s.tgz" % (s.mirror, s.version, name), sha256 = s.sha256, dest = archive, mode = "0644", _become = True)
    file.unpack(h, host_src = archive, dest = dest, creates = dest + "/bin/kafka-server-start.sh", strip = 1, _become = True)
    bash_scripts(h, p, dest + "/bin")

    # The user kafka reads its settings, and only the root user changes them.
    for d in [ETC, ETC + "/tls"]:
        file.directory(h, path = d, owner = "root", group = "kafka", mode = "0750", _become = True)
    file.directory(h, path = DATA, owner = "kafka", group = "kafka", mode = "0750", _become = True)
    read = lambda f: local.read(src = "kafka/templates/" + f).out.content
    # Kafka takes the key and the certificate from one file.
    pem = template.render("{{.key}}\n{{.cert}}", key = s.keys[h.name], cert = s.certs[h.name])
    # What Kafka reads when it starts: the release in use, the certificates, the
    # settings, the log and the service. Any of them that changes asks for a restart.
    changed = [
        file.link(h, path = HOME, target = dest, force = True, _become = True).changed,
        file.content(h, path = ETC + "/tls/ca.crt", data = s.ca, mode = "0644", _become = True).changed,
        file.content(h, path = ETC + "/tls/server.pem", secret_data = pem, mode = "0640", group = "kafka", _become = True).changed,
        file.content(h, path = ETC + "/server.properties", mode = "0644", _become = True, data = template.render(
            read("server.properties"), id = i + 1, address = h.address, port = s.port, controller_port = s.controller_port,
            voters = ",".join(["%d@%s:%d" % (n + 1, m.address, s.controller_port) for n, m in enumerate(hosts)]),
            retention_hours = s.retention_hours)).changed,
        file.content(h, path = ETC + "/log4j2.yaml", mode = "0644", _become = True, data = read("log4j2.yaml")).changed,
        # EXTRA_ARGS, empty: no log of the garbage collector
        daemon(h, p, "kafka", description = "Apache Kafka", command = HOME + "/bin/kafka-server-start.sh", args = [ETC + "/server.properties"],
               user = "kafka", nofile = 100000, env = {
                   "EXTRA_ARGS": "", "LOG_DIR": DATA, "KAFKA_HEAP_OPTS": "-Xmx" + s.heap,
                   "KAFKA_LOG4J_OPTS": "-Dlog4j2.configurationFile=%s/log4j2.yaml" % ETC,
               }),
    ]
    # For the scripts that this module runs on the host; Kafka itself does not read it.
    file.content(h, path = ETC + "/client.properties", mode = "0644", _become = True, data = read("client.properties"))
    # Once in the life of a member. A storage of another cluster is refused, and never
    # formatted again.
    cmd.ensure(h, src = "kafka/scripts/format.sh", args = [s.cluster_id], _become = "kafka")
    return any(changed)

def topic(h, name, partitions = 1, replication = 3, port = 9092):
    """Creates a topic, once.

    A topic that is there stays as it is: neither its partitions nor its replicas
    are changed.

    Args:
      h (host): a member of a cluster that runs.
      name (string): the topic.
      partitions (int): in how many parts it is, and so how many clients of a group
        can read it at the same time.
      replication (int): on how many hosts each part is.
      port (int): the port of the brokers.

    Fails:
      When Kafka refuses, such as for more replicas than there are brokers.

    Example:
      topic(hosts[0], "orders", partitions = 6)
    """
    cmd.ensure(h, src = "kafka/scripts/topic.sh", args = ["%s:%d" % (h.address, port), name, str(partitions), str(replication)], _become = "kafka")

def status(h, port = 9092):
    """Tells how the cluster is, as one member sees it.

    It changes nothing.

    Args:
      h (host): the member to ask.
      port (int): the port of the brokers.

    Returns:
      struct: leader, the node ID of the active controller; controllers, by node ID
        the time when each last kept up, in milliseconds; brokers, the node IDs of
        those that serve; and lagging, the partitions that lack a replica.

    Fails:
      When h does not answer, or there is not exactly one active controller.

    Example:
      lagging = status(hosts[0]).lagging
    """
    out = cmd.query(h, src = "kafka/scripts/status.sh", args = ["%s:%d" % (h.address, port)], _become = "kafka").out.stdout
    lines = [l.split(" ") for l in out.splitlines()]
    controllers = [l for l in lines if l[0] == "controller" and l[2] in ["Leader", "Follower"]]
    leaders = [int(l[1]) for l in controllers if l[2] == "Leader"]
    if len(leaders) != 1:
        fail("kafka: %d active controllers" % len(leaders))
    return struct(
        leader = leaders[0],
        controllers = {int(l[1]): int(l[3]) for l in controllers},
        brokers = [int(l[1]) for l in lines if l[0] == "broker"],
        lagging = [l[1] for l in lines if l[0] == "lagging"],
    )

def ready(hosts, port = 9092):
    """Fails unless the cluster is whole.

    That is when every member is among the controllers and keeps up, every broker
    serves, and no partition lacks a replica. Use it with retry(), to wait for the
    cluster.

    Args:
      hosts (list[host]): all the members, in the order that cluster() had.
      port (int): the port of the brokers.

    Returns:
      string: the name of the active controller.

    Fails:
      When a member is missing or late; the error names it.

    Example:
      active = retry(lambda: ready(hosts), attempts = 60, delay = "3s")
    """
    st = status(hosts[0], port)
    for i, h in enumerate(hosts):
        # a follower that is down stays in the list, and falls behind
        if st.controllers[st.leader] - st.controllers.get(i + 1, 0) > 5000:
            fail("kafka: the controller of %s is not in the quorum, or lags" % h.name)
        if i + 1 not in st.brokers:
            fail("kafka: the broker of %s does not serve" % h.name)
    if st.lagging:
        fail("kafka: %d partitions lack a replica, such as %s" % (len(st.lagging), st.lagging[0]))
    return hosts[st.leader - 1].name
