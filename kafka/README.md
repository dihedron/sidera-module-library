# Kafka cluster

An [Apache Kafka](https://kafka.apache.org) cluster in KRaft mode, without ZooKeeper, over mutual TLS. For Debian, Ubuntu, Rocky Linux, AlmaLinux, Alpine and FreeBSD hosts, in any mix; three or five members, each a broker and a controller.

- Kafka comes from Apache's release archive, checked against the SHA-256 you give, and runs on Java 21 (17 on Debian 12).
- Every connection shows a certificate of the cluster's CA: between members, and from clients. There is no listener without TLS.
- Each partition is on three hosts, and a write counts once two have it. Topics are made on purpose, with `topic()`.
- A change restarts one member after another, each once the cluster is whole again.

Whoever holds a certificate of the CA can do everything in the cluster. Give Kafka a CA of its own.

## Running it

```bash
# once, and keep it: the cluster's id
head -c 16 /dev/urandom | base64 | tr +/ -_ | tr -d =
sidera course apply -f fleet.star -p hosts=group:kafka -p tls=pki -p cluster_id=ID \
  -p version=4.4.0 -p sha256=5d46df16e8dbd228fed83c3e6fc4306916cf3d9156184a7fc2462e9ad9711a7d \
  kafka/install.star
```

`pki/` holds `ca.crt`, and `NAME.crt` and `NAME.key` for each member. A member's certificate names its address and `127.0.0.1`, and is for a server and a client.

Keep the hosts in the same order: it gives them their node ids.

## From a project

```python
load("@git//github.com/dihedron/sidera-module-library:kafka/cluster.star@v0.11.0", "cluster", "settings", "topic")

REQUIRES = requires(
    sidera = "[0.13.0,)",
    modules = {"github.com/dihedron/sidera-module-library": "[0.11.0,)"},
)

def main(ctx):
    hosts = [h for h in ctx.fleet.select("group:kafka")]
    cluster(hosts, settings(
        ca = ca_pem,
        certs = {h.name: cert_pem[h.name] for h in hosts},
        keys = {h.name: secret("vault:pki/kafka/" + h.name) for h in hosts},
        cluster_id = "VEHtzLVKTLKyRLXla3Z9IA",
        version = "4.4.0", sha256 = "5d46df16e8dbd228fed83c3e6fc4306916cf3d9156184a7fc2462e9ad9711a7d",
    ))
    topic(hosts[0], "orders", partitions = 6)
```

## Tests

`sidera course test kafka` covers a cluster of five systems, the restart of one member after another, the refusals, and what makes a cluster ready. Applied to the library's lab on 2026-12-26: a cluster of Rocky Linux 9, Ubuntu 24.04, Alpine 3.23, AlmaLinux 9 and Debian 12, and one of three Rocky Linux 9 hosts, with SELinux enforcing. Both failed over, came back after the restart of every host, and did not change when applied again; the first was also upgraded while a producer wrote, and lost no record. See the manual.

## Manual

The module's manual, [`manual.adoc`](manual.adoc), holds every setting and function. Each release of the library attaches it as a PDF.
