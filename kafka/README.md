# Kafka cluster

An [Apache Kafka](https://kafka.apache.org) cluster in KRaft mode, without ZooKeeper, over mutual TLS. For Debian, Ubuntu, Rocky Linux, AlmaLinux, Alpine and FreeBSD hosts, in any mix; three or five members, each a broker and a controller.

- Kafka comes from Apache's release archive, checked against its SHA-256, and runs on Java 21 (17 on Debian 12).
- Every connection shows a certificate of the cluster's CA: between members, and from clients. There is no listener without TLS.
- Each partition is on three hosts, and a write counts once two have it. Topics are made on purpose, with `topic()`.
- A change restarts one member after another, each once the cluster is whole again.

Whoever holds a certificate of the CA can do everything in the cluster. Give Kafka a CA of its own.

## Running it

```bash
sidera course apply -f fleet.star kafka/install.star                                      # with certificates of its own
sidera course apply -f fleet.star kafka/status.star                                       # who leads, and how each member is
sidera course apply -f fleet.star -p node=leader kafka/stop.star                          # any member: its service stops
sidera course apply -f fleet.star -p node=k1 kafka/rejoin.star
sidera course apply -f fleet.star -p version=4.4.0 kafka/upgrade.star                     # one member at a time
sidera course apply -f fleet.star kafka/uninstall.star                                    # the records stay
```

The CA is in `secrets/kafka-NAME`, which Git must ignore: keep a copy. For certificates of yours give `-p tls=pki`: `pki/` holds `ca.crt`, and `NAME.crt` and `NAME.key` for each member. A member's certificate names its address and `127.0.0.1`, and is for a server and a client.

Keep the hosts in the same order: it gives them their node ids.

## From a project

```python
load("@git//github.com/dihedron/sidera-module-library:kafka/cluster.star@v0.12.0", "cluster", "settings", "topic")

REQUIRES = requires(
    sidera = "[0.18.0,)",
    modules = {"github.com/dihedron/sidera-module-library": "[0.12.0,)"},
)

def main(ctx):
    hosts = [h for h in ctx.fleet.select("group:kafka")]
    cluster(hosts, settings(name = "orders"))
    topic(hosts[0], "orders", partitions = 6)
```

## Tests

`sidera course test kafka` covers a cluster of five systems, the restart of one member after another, the refusals, and what makes a cluster ready. Applied to the library's lab on 2026-12-26: a cluster of Rocky Linux 9, Ubuntu 24.04, Alpine 3.23, AlmaLinux 9 and Debian 12, and one of three Rocky Linux 9 hosts, with SELinux enforcing. Both failed over, came back after the restart of every host, and did not change when applied again; the first was also upgraded while a producer wrote, and lost no record. See the manual.

## Manual

The module's manual, [`manual.adoc`](manual.adoc), holds every setting and function. Each release of the library attaches it as a PDF.
