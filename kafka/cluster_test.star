"""Tests of kafka/cluster.star against mocked operations.

sidera course test kafka
"""

load("//kafka/cluster.star", "cluster", "find_id", "ready", "settings", "topic")

def system(family, id, version, arch = "x86_64"):
    return {"returns": {"os": {"family": family, "id": id, "version": version, "name": id + " " + version, "kernel": "Linux", "release": "6", "arch": arch, "hostname": "h"}}}

SYSTEMS = {
    "k1": system("debian", "ubuntu", "24.04"), "k2": system("debian", "debian", "12"), "k3": system("redhat", "rocky", "9.7"),
    "k4": system("redhat", "almalinux", "9.7"), "k5": system("alpine", "alpine", "3.23"),
}
ID = "VEHtzLVKTLKyRLXla3Z9IA"

def nodes(n = 5):
    return [host("k%d" % i, address = "10.0.0.%d" % i) for i in range(1, n + 1)]

def config(hosts, **kw):
    kw = dict({"cluster_id": ID}, **kw)
    return settings(
        ca = "CA PEM", certs = {h.name: "CERT " + h.name for h in hosts}, keys = {h.name: secret("env:KEY_" + h.name) for h in hosts},
        version = "4.4.0", sha256 = "f" * 64, **kw
    )

def state(n, leader = 1, late = [], down = [], lagging = []):
    """What status.sh prints for n members."""
    return "".join(
        ["controller %d %s %d\n" % (i, "Leader" if i == leader else "Follower", 1000000 - (60000 if i in late else 300)) for i in range(1, n + 1)] +
        ["controller 9 Observer 1000000\n"] +
        ["broker %d\n" % i for i in range(1, n + 1) if i not in down] +
        ["lagging %s\n" % l for l in lagging],
    )

def installed(n = 5, changed = False, started = False, systems = SYSTEMS, ids = {}, have = "4.4.0", other = False, simulated = False):
    """The hosts: the clusters of their storages by name, the release they have, or
    get, and whether they trust another CA."""
    def query(c):
        src, args = c.args["src"], c.args["args"]
        out = state(n, leader = 2)
        if src == "kafka/scripts/installed.sh":
            out = "" if simulated else have
        elif src == "kafka/scripts/id.sh":
            out = ids.get(c.host, "") if args[0] == "have" else " 00 01 02 03 04 05 06 07\n 08 09 0a 0b 0c 0d 0e ff\n"
        elif src == "certs/scripts/other.sh":
            out = "other" if other else ""
        elif src == "certs/scripts/public.sh":
            out = "" if simulated else "PUBLIC " + c.host
        return {"returns": {"stdout": out}}

    mock.op("facts.gather", answer = lambda c: systems[c.host])
    mock.op("cmd.query", answer = query)
    mock.op("local.write")
    mock.op("local.ca", returns = {"certificate": "OWN CA"})
    mock.op("local.certificate", answer = lambda c: {"returns": {"certificate": "FOR " + c.args["public_key"]}})
    for op in ["cmd.ensure", "file.directory", "file.download", "file.unpack", "file.link", "pkg.package", "user.group", "user.user", "service.restart"]:
        mock.op(op)
    mock.op("file.content", changed = changed)
    mock.op("service.service", changed = started)

def test_mixed_cluster(ctx):
    installed(started = True, changed = True)
    hosts = nodes()
    assert.eq(cluster(hosts, config(hosts)), "k2")
    java = {c.host: c.args["name"] for c in mock.calls("pkg.package") if c.args["update_cache"]}
    assert.eq([java[h.name] for h in hosts], ["openjdk-21-jre-headless", "openjdk-17-jre-headless", "java-21-openjdk-headless", "java-21-openjdk-headless", "openjdk21-jre-headless"])
    assert.eq([c.args["name"] for c in mock.calls("pkg.package") if c.host == "k5"], ["openjdk21-jre-headless", "bash", "gcompat", "curl", "tar"])
    conf = {c.host: c.args["data"] for c in mock.calls("file.content") if c.args["path"] == "/etc/kafka/server.properties"}
    for line in ["node.id=3\n", "@10.0.0.1:9093,2@10.0.0.2:9093,3@10.0.0.3:9093,4@", "advertised.listeners=SSL://10.0.0.3:9092\n", "ssl.client.auth=required\n", "auto.create.topics.enable=false\n"]:
        assert.contains(conf["k3"], line)
    assert.true("PLAINTEXT" not in conf["k3"], "no listener without TLS")
    paths = [c.args["path"] for c in mock.calls("file.content") if c.host == "k5"]
    assert.true("/etc/init.d/kafka" in paths, "OpenRC on Alpine")
    assert.eq(mock.calls("file.download")[0].args["url"], "https://downloads.apache.org/kafka/4.4.0/kafka_2.13-4.4.0.tgz")
    assert.eq(sorted([c.host for c in mock.calls("cmd.ensure") if c.args["src"] == "kafka/scripts/format.sh" and c.args["args"] == [ID]]), ["k1", "k2", "k3", "k4", "k5"])
    # they have just started: nothing to restart
    assert.eq(mock.calls("service.restart"), [])

def test_the_key_is_a_secret(ctx):
    installed()
    hosts = nodes()
    cluster(hosts, config(hosts))
    pem = [c.args for c in mock.calls("file.content") if c.args["path"] == "/etc/kafka/tls/server.pem"]
    assert.eq(len(pem), 5)
    assert.eq((type(pem[0]["secret_data"]), pem[0]["mode"]), ("secret", "0640"))

def test_a_change_restarts_one_after_another(ctx):
    installed(n = 3, changed = True)
    hosts = nodes(3)
    cluster(hosts, config(hosts))
    assert.eq([c.host for c in mock.calls("service.restart")], ["k1", "k2", "k3"])
    # the cluster is whole before the first restart, and after each
    assert.eq(len([c for c in mock.calls("cmd.query") if c.args["src"] == "kafka/scripts/status.sh"]), 4)

def test_no_change_no_restart(ctx):
    installed(n = 3)
    hosts = nodes(3)
    cluster(hosts, config(hosts))
    assert.eq(mock.calls("service.restart"), [])

def test_refusals(ctx):
    installed(systems = dict(SYSTEMS, k2 = system("suse", "opensuse-leap", "15.6")))
    assert.fails(lambda: cluster(nodes(4), config(nodes(4))), "a cluster has 3 or 5")
    assert.fails(lambda: cluster(nodes(3), config(nodes(2))), "no certificate or key for k3")
    assert.fails(lambda: cluster(nodes(3), config(nodes(3))), "k2 runs opensuse-leap 15.6")
    assert.fails(lambda: config(nodes(3), cluster_id = "short"), "want 22 letters")
    assert.fails(lambda: config(nodes(3), cluster_id = "$" * 22), "want 22 letters")
    assert.eq(mock.calls("file.content") + mock.calls("pkg.package"), [])

def test_own_certificates_and_id(ctx):
    installed(n = 3)
    cluster(nodes(3), settings(name = "orders"))
    assert.eq([c.args["dest"] for c in mock.calls("local.ca")], ["secrets/kafka-orders/ca"])
    pem = {c.host: c.args["args"] for c in mock.calls("cmd.ensure") if c.args["src"] == "kafka/scripts/pem.sh"}
    assert.eq(pem["k2"], ["/etc/kafka/tls", "FOR PUBLIC k2"])
    # no private key is sent
    assert.eq([c for c in mock.calls("file.content") if c.args["path"].endswith("server.pem")], [])
    # the 16 bytes of the mock, in base64
    assert.eq({c.args["args"][0]: True for c in mock.calls("cmd.ensure") if c.args["src"] == "kafka/scripts/format.sh"}.keys(), ["AAECAwQFBgcICQoLDA0O_w"])

def test_the_id_that_is_there(ctx):
    installed(ids = {"k2": ID})
    assert.eq(find_id(nodes(3)), ID)
    installed(ids = {"k1": "other", "k2": ID})
    assert.fails(lambda: find_id(nodes(3)), "different clusters: k1: other, k2: " + ID)

def test_what_is_not_replaced(ctx):
    installed(other = True)
    assert.fails(lambda: cluster(nodes(3), settings()), "another CA made the cluster")
    installed(have = "4.10.0")
    assert.fails(lambda: cluster(nodes(3), settings()), "k1 has 4.10.0, newer than 4.4.0")
    assert.eq(mock.calls("file.content") + mock.calls("pkg.package"), [])
    assert.fails(lambda: settings(version = "4.9.9"), "give its sha256")
    assert.fails(lambda: settings(certs = {"k1": "CERT"}), "without the CA")
    assert.fails(lambda: settings(name = "a b"), "want letters")

def test_simulation_of_a_new_cluster(ctx):
    installed(simulated = True)
    assert.eq(cluster(nodes(3), settings()), "simulated")

def test_ready(ctx):
    hosts = nodes(3)

    def says(out, want):
        mock.op("cmd.query", returns = {"stdout": out})
        assert.fails(lambda: ready(hosts), want)

    says("", "0 active controllers")
    says(state(3, late = [3]), "the controller of k3")
    says(state(2), "the controller of k3")
    says(state(3, down = [2]), "the broker of k2 does not serve")
    says(state(3, lagging = ["orders-1", "orders-2"]), "2 partitions lack a replica, such as orders-1")
    mock.op("cmd.query", returns = {"stdout": state(3, leader = 3)})
    assert.eq(ready(hosts), "k3")

def test_topic(ctx):
    mock.op("cmd.ensure")
    topic(nodes(1)[0], "orders", partitions = 6)
    assert.eq(mock.calls("cmd.ensure")[0].args["args"], ["10.0.0.1:9092", "orders", "6", "3"])

def test_freebsd(ctx):
    freebsd = {"returns": {"os": {"family": "freebsd", "id": "freebsd", "version": "15.2", "name": "FreeBSD 15.2", "kernel": "FreeBSD", "release": "15.2", "arch": "amd64", "hostname": "h"}}}
    installed(n = 3, systems = dict(SYSTEMS, k3 = freebsd))
    hosts = nodes(3)
    cluster(hosts, config(hosts))
    assert.eq([c.args["name"] for c in mock.calls("pkg.package") if c.host == "k3"], ["openjdk21-jre", "bash", "curl"])
    bash = [(c.host, c.args["args"]) for c in mock.calls("cmd.ensure") if c.args["src"] == "platform/scripts/bash.sh"]
    assert.eq(bash, [("k3", ["/opt/kafka_2.13-4.4.0/bin", "/usr/local/bin/bash"])])
    assert.eq([c.host for c in mock.calls("file.directory") if c.args["path"] == "/opt"], ["k3"])
