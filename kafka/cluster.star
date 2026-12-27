"""A Kafka cluster in KRaft mode, each host a broker and a controller, over
mutual TLS. Debian, Ubuntu, RHEL-like, Alpine and FreeBSD hosts, in any mix;
three or five members.

    cluster(hosts, settings(...))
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

HOME = "/opt/kafka"
ETC = "/etc/kafka"
DATA = "/var/lib/kafka"
CACHE = "/var/cache/kafka"

# Java, and what Kafka's scripts and native libraries need: bash, and on
# Alpine the C library's names of glibc. FreeBSD has a tar of its own
PACKAGES = {
    "debian": ["openjdk-21-jre-headless"],
    "redhat": ["java-21-openjdk-headless"],
    "alpine": ["openjdk21-jre-headless", "bash", "gcompat"],
    "freebsd": ["openjdk21-jre", "bash"],
}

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
    """What a cluster needs.

    ca: the PEM of the CA that signs the certificates of the members and of
      the clients. Whoever has a certificate of it can do everything: give
      Kafka a CA of its own.
    certs, keys: by host name, the PEM of each member's certificate (for its
      address and 127.0.0.1, as a server and as a client) and its key, a
      secret, in PKCS#8 (BEGIN PRIVATE KEY).
    cluster_id: made once, with kafka-storage.sh random-uuid, or with
      head -c 16 /dev/urandom | base64 | tr +/ -_ | tr -d =
    version, sha256: the release, and the SHA-256 of
      kafka_SCALA-VERSION.tgz. Apache publishes its SHA-512 only.
    mirror: where VERSION/kafka_SCALA-VERSION.tgz is. The default keeps recent
      releases only; https://archive.apache.org/dist/kafka keeps them all.
    heap: the most memory of Java's heap, such as 1g.
    """
    if len(cluster_id) != 22 or [c for c in cluster_id.elems() if c not in UUID]:
        fail("kafka: cluster_id %r: want 22 letters, digits, - and _ (16 bytes in base64)" % cluster_id)
    return struct(
        ca = ca, certs = certs, keys = keys, cluster_id = cluster_id, version = version, sha256 = sha256,
        scala = scala, mirror = mirror, port = port, controller_port = controller_port, heap = heap,
        retention_hours = retention_hours,
    )

def cluster(hosts, s):
    """Installs and starts the cluster; returns the name of the active
    controller. The order of hosts gives them their node ids: never change it.

    A change restarts one member after another, each once the cluster is whole
    again."""
    if len(hosts) not in [3, 5]:
        fail("kafka: %d hosts: a cluster has 3 or 5" % len(hosts))
    for h in hosts:
        if h.name not in s.certs or h.name not in s.keys:
            fail("kafka: no certificate or key for %s" % h.name)
    ps = platforms(hosts, sorted(PACKAGES), "kafka")
    whole = lambda: ready(hosts, s.port)
    changed = join([spawn(member, s, hosts, i, ps[h.name]) for i, h in enumerate(hosts)])

    # the members start together: each waits for the quorum
    started = join([spawn(lambda h: running(h, ps[h.name], "kafka"), h) for h in hosts])
    active = retry(whole, attempts = 60, delay = "3s")
    for h, c, new in zip(hosts, changed, started):
        if c and not new:
            service.restart(h, name = "kafka", _become = True)
            active = retry(whole, attempts = 60, delay = "3s")
    return active

def member(s, hosts, i, p):
    """Java, Kafka, the configuration, the storage and the service of the i-th
    member; returns whether something changed that a restart must bring in."""
    h = hosts[i]
    packages = PACKAGES[p.family]
    if p.os_id == "debian" and p.version == "12":
        packages = ["openjdk-17-jre-headless"]  # it has no Java 21
    for n, name in enumerate(packages + (["curl", "tar"] if p.kernel == "linux" else ["curl"])):
        pkg.package(h, name = name, update_cache = n == 0, _become = True)
    places(h, p, ["/opt", "/var/lib"])
    user.group(h, name = "kafka", system = True, _become = True)
    user.user(h, name = "kafka", group = "kafka", system = True, home = DATA, shell = p.nologin, create_home = False, _become = True)

    name = "kafka_%s-%s" % (s.scala, s.version)
    archive = "%s/%s.tgz" % (CACHE, name)
    dest = "/opt/" + name
    file.directory(h, path = CACHE, mode = "0755", _become = True)
    file.download(h, url = "%s/%s/%s.tgz" % (s.mirror, s.version, name), sha256 = s.sha256, dest = archive, mode = "0644", _become = True)
    file.unpack(h, host_src = archive, dest = dest, creates = dest + "/bin/kafka-server-start.sh", strip = 1, _become = True)
    bash_scripts(h, p, dest + "/bin")

    for d in [ETC, ETC + "/tls"]:
        file.directory(h, path = d, owner = "root", group = "kafka", mode = "0750", _become = True)
    file.directory(h, path = DATA, owner = "kafka", group = "kafka", mode = "0750", _become = True)
    read = lambda f: local.read(src = "kafka/templates/" + f).out.content
    pem = template.render("{{.key}}\n{{.cert}}", key = s.keys[h.name], cert = s.certs[h.name])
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
    file.content(h, path = ETC + "/client.properties", mode = "0644", _become = True, data = read("client.properties"))
    cmd.ensure(h, src = "kafka/scripts/format.sh", args = [s.cluster_id], _become = "kafka")
    return any(changed)

def topic(h, name, partitions = 1, replication = 3, port = 9092):
    """Creates the topic name, once: one that exists stays as it is."""
    cmd.ensure(h, src = "kafka/scripts/topic.sh", args = ["%s:%d" % (h.address, port), name, str(partitions), str(replication)], _become = "kafka")

def status(h, port = 9092):
    """The state of the cluster as h sees it: leader, the node id of the
    active controller; controllers, by node id the time each last kept up, in
    milliseconds; brokers, the node ids of those that serve; and lagging, the
    partitions that lack a replica. Fails without one active controller."""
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
    """The name of the active controller, once every host is in the quorum and
    keeps up with it, every broker serves, and no partition lacks a replica;
    fails before. Retry it."""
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
