# Patroni cluster

PostgreSQL from [PGDG](https://www.postgresql.org/download/linux/), managed by [Patroni](https://patroni.readthedocs.io), with an [etcd](https://etcd.io) member on each host, over TLS. For Debian and Ubuntu hosts; three or five members. Taken from the state store of veho's lab.

- PGDG's signing key is trusted only when its fingerprint is the pinned one, and etcd comes from its release, checked against the published `SHA256SUMS`.
- The first host bootstraps the cluster and the others join it. Replication is synchronous in quorum mode with one synchronous standby, `pg_rewind` is on, and clients connect with TLS 1.3 and SCRAM.
- `pg_hba` admits the members, and the CIDRs of `clients`.

## Running it

```bash
sidera course apply -f fleet.star -p hosts=group:db -p tls=pki \
  -p postgres_password=env:PG_PASSWORD -p replicator_password=env:REPL_PASSWORD \
  patroni/site.star
```

`pki/` holds `ca.crt`, and `NAME.crt` and `NAME.key` for each member. A member's certificate names its address and `127.0.0.1`. `sidera course preflight patroni/site.star` lists the other parameters, such as `pg_major`, `etcd_version` and `clients`.

## From a project

```python
load("@git//github.com/dihedron/sidera-module-library:patroni/cluster.star@v0.2.0", "cluster", "settings")

def main(ctx):
    db = [h for h in ctx.fleet.select("group:db")]
    leader = cluster(db, settings(
        ca = ca_pem,
        certs = {h.name: cert_pem[h.name] for h in db},
        keys = {h.name: secret("vault:pki/db/" + h.name) for h in db},
        postgres_password = secret("vault:db/postgres"),
        replicator_password = secret("vault:db/replicator"),
    ))
```

`cluster` returns the name of the leader once every member streams. Certificates are given as text and keys as secrets, not as paths: a module from Git reads files of its own repository only.

## Tests

`sidera course test patroni` covers the hash of etcd's release, the pinned PGDG key, the units (rendered from the real templates) and the order of the start, and the cluster's readiness. `patroni.yml` holds the passwords, so it is rendered only when a run reveals them, never in a test. Applied to the library's lab on 2026-12-25 (three Debian 12 machines): 98 s, then 3.1 s with no change; see the manual.

## Manual

The module's manual, [`manual.adoc`](manual.adoc), holds every setting and function. Each release of the library attaches it as a PDF.
