# etcd cluster

[etcd](https://etcd.io) over mutual TLS, on one, three or five hosts: Debian, Ubuntu, Rocky Linux, AlmaLinux, Alpine and FreeBSD, in any mix. The [Patroni module](../patroni) loads it.

- etcd comes from its release, checked against the published `SHA256SUMS`, or on FreeBSD from its package, and runs as its own user.
- Members and clients get in with a certificate of the cluster's CA only. Whoever has one can change everything: give etcd a CA of its own.
- A change restarts one member after another, each once the cluster is whole again.

```bash
sidera course apply -f fleet.star -p hosts=group:etcd etcd/install.star
```

The course makes the certificates: the CA is in `secrets/etcd-etcd/`, which Git ignores, and each member keeps a key of its own. To give yours, add `-p tls=pki`. `pki/` then holds `ca.crt`, and `NAME.crt` and `NAME.key` for each member. A member's certificate names its address and `127.0.0.1`, for a server and a client. [`etcd/drill.star`](drill.star) stops the leader of a running cluster and takes it back.

[`etcd/upgrade.star`](upgrade.star) moves a running cluster to another release, and [`etcd/uninstall.star`](uninstall.star) removes it; the data stay unless told otherwise.

## Manual

The module's manual, [`manual.adoc`](manual.adoc), holds every setting and function. Each release of the library attaches it as a PDF.
