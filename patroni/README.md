# Patroni cluster

PostgreSQL from [PGDG](https://www.postgresql.org/download/linux/), managed by [Patroni](https://patroni.readthedocs.io), with the [etcd module](../etcd) on the same hosts, or on others, over TLS. For Debian, Ubuntu, Rocky Linux and AlmaLinux hosts, in any mix; three or five members. Not for Alpine, which PGDG has no packages for. Taken from the state store of veho's lab.

- PGDG's signing key is trusted only when its fingerprint is the pinned one.
- Patroni reaches etcd over mutual TLS. A cluster made by the library before 0.7.0, whose etcd was in the clear, is moved without stopping PostgreSQL: see the manual.
- The first host bootstraps the cluster and the others join it. Replication is synchronous in quorum mode with one synchronous standby, `pg_rewind` is on, and clients connect with TLS 1.3 and SCRAM.
- Text sorts the same on every system: databases use PostgreSQL's builtin `C.UTF-8` order (the locale `C` before version 17), so a replica on another distribution can trust its indexes.
- `pg_hba` admits the members, and the CIDRs of `clients`. `database()` makes a database and its role.

## Running it

```bash
sidera course apply -f fleet.star -p hosts=group:db patroni/install.star
```

The course makes the certificates and the passwords. The CAs and the passwords are in `secrets/patroni-pg/` and `secrets/etcd-pg/`, which Git ignores, and each member keeps keys of its own.

To give yours, add `-p tls=pki -p postgres_password=env:PG_PASSWORD -p replicator_password=env:REPL_PASSWORD`, or any of them. `pki/` holds `ca.crt`, and `NAME.crt` and `NAME.key` for each member. A member's certificate names its address and `127.0.0.1`, for a server and a client. `sidera course preflight patroni/install.star` lists the other parameters, such as `pg_major`, `etcd_hosts` and `clients`.

## Looking after it

```bash
sidera course apply -f fleet.star patroni/status.star                # who leads, and how each member is
sidera course apply -f fleet.star -p node=db2 patroni/stop.star      # any member, the leader too
sidera course apply -f fleet.star -p node=db2 patroni/rejoin.star
sidera course apply -f fleet.star -p pg_version=17.12 patroni/upgrade.star
sidera course apply -f fleet.star patroni/uninstall.star             # the data stay
```

## From a project

```python
load("@git//github.com/dihedron/sidera-module-library:patroni/cluster.star@v0.12.0", "cluster", "settings")

REQUIRES = requires(
    sidera = "[0.18.0,)",
    modules = {"github.com/dihedron/sidera-module-library": "[0.12.0,)"},
)

def main(ctx):
    db = [h for h in ctx.fleet.select("group:db")]
    leader = cluster(db, settings(
        scope = "shop",
        postgres_password = secret("vault:kv/shop#postgres"),    # without them, two are made
        replicator_password = secret("vault:kv/shop#replicator"),
    ))
```

`cluster` returns the name of the leader once every member streams. Certificates of your own are given as text (`ca`, `certs`) and keys as secrets (`keys`), not as paths: a module from Git reads files of its own repository only.

## Tests

`sidera course test patroni` covers the pinned PGDG keys, a mixed cluster, the refusals, the units (rendered from the real templates), the order of the start, the move off an etcd in the clear, and the cluster's readiness. `patroni.yml` holds the passwords, so it is rendered only when a run reveals them, never in a test. Applied to the library's lab on 2026-12-26: a cluster of Ubuntu 24.04, Debian 12 and Rocky Linux 9, and one of three Rocky Linux 9 hosts, with SELinux enforcing. Both failed over, came back after the restart of every host, sorted text alike on every member, and did not change when applied again; see the manual.

## Manual

The module's manual, [`manual.adoc`](manual.adoc), holds every setting and function. Each release of the library attaches it as a PDF.
