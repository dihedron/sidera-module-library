# sidera-module-library

Modules for [sidera](https://github.com/dihedron/sidera), the agentless automation engine: recipes to apply as they are, or to load into your own courses.

| Module | What it does |
| --- | --- |
| [`cis/ubuntu-24.04`](cis/ubuntu-24.04) | CIS hardening of Ubuntu 24.04, level 1 or 2, and its score with OpenSCAP |
| [`cis/rocky-9`](cis/rocky-9) | CIS hardening of Rocky Linux 9, level 1 or 2, and its score with OpenSCAP |
| [`iam`](iam) | OpenLDAP with a tree of people, groups and service accounts, and Keycloak with its realms, over TLS |
| [`openbao`](openbao) | An OpenBao cluster on Raft, over TLS: init with PGP-encrypted shares, unseal, policies, secrets engines and auth methods |
| [`patroni`](patroni) | A Patroni cluster: PostgreSQL from PGDG and etcd, over TLS, on Debian, Ubuntu, Rocky Linux and AlmaLinux hosts |

Coming: a Kafka cluster.

## Status

0.3.0: OpenBao and IAM run on Debian, Ubuntu, Rocky Linux, AlmaLinux and Alpine hosts, and one OpenBao cluster can mix them. Needs sidera 0.8 or later.

New in 0.3.0:

- `openbao`: a cluster's hosts may run different systems. OpenBao comes from the archive of its release, for x86-64 and arm64, 2.7.4 by default. `openbao/drill.star` checks a cluster by failing over its active member and restarting every host.
- `iam`: OpenLDAP and Keycloak on the same systems, Keycloak not on Debian 12, which lacks Java 21. `iam/site.star` can install one without the other. On RHEL-like hosts OpenLDAP's server comes from EPEL, which the module enables only with `epel = True`. Keycloak is 26.8.4 by default.
- `lib/platform.star`: what a module asks a host before it changes anything (its family, architecture and init system), and one way to write a service for systemd and for OpenRC.

Before upgrading from 0.2.0:

- **OpenBao from the package is refused.** Take a snapshot first (`bao operator raft snapshot save`). On every member, run `systemctl stop openbao`, then `apt-get remove openbao`, never `purge`, which deletes the user that owns the data. The data stays in `/opt/openbao/data`. Then apply the module: the members start sealed, so have the key shares ready to unseal them. The cluster is down from the first step until then.
- **An OpenLDAP directory made by 0.2.0 is refused.** Export it with `slapcat`, move the old database away, and give the entries as the `tree`.
- **Keycloak restarts** when a realm, a certificate or a setting changes; before, the change waited for the next restart.

Known limits:

- `patroni` still needs Debian or Ubuntu hosts, on x86-64. RHEL-like hosts come next; Alpine will not be supported. A Kafka module comes next too.
- Keycloak is unpacked once: on a host that has it, a new `version` changes nothing.
- arm64 is supported by `openbao` and `iam`, but the lab has only tested x86-64.
- On Alpine, nothing rotates the services' logs.

Tested on the library's lab on 2026-12-26, with SELinux enforcing on Rocky Linux and AlmaLinux: OpenBao on five systems in one cluster and on three Rocky Linux hosts, with a failover and a restart of every host; OpenLDAP and Keycloak across systems; Patroni on Debian 12; and the upgrade of an OpenBao cluster from 0.2.0 on Debian 12, which kept its secrets. A second run changed nothing. The CIS modules have not changed since 0.2.0.

## Using a module

From a clone, on your fleet:

```bash
sidera course apply -f fleet.star -p level=1 cis/ubuntu-24.04/site.star
```

From your own project, once sidera has modules from Git (sidera 0.6):

```python
load("@git//github.com/dihedron/sidera-module-library:cis/ubuntu-24.04/site.star@v0.3.0", "harden")
```

`sidera module lock` pins the library to a commit and a hash of its files, and every run checks them: nothing changes under you until you run `sidera module lock --update`.

## How the library is built

- Each module is a directory. Paths in loads and in `src` start at the root of the library: `load("//cis/ubuntu-24.04/rules/common.star", ...)`, `src = "cis/ubuntu-24.04/rules/setup_modules.sh"`.
- A module's scripts are POSIX `sh`, next to the code that runs them, and pass `shellcheck -s sh`.
- Every module has tests in `*_test.star`, run by `sidera course test` against mocked operations, with no host.
- Every module has a manual, `MODULE/manual.adoc`: `make docs` builds them, and each release attaches them as PDFs, `sidera-module-NAME-manual-VERSION.pdf`, with their `checksums.txt`.
- [`lab/`](lab) applies the modules that install services to LXD virtual machines before a release, and checks that a second run changes nothing.
- Releases are tags (`v0.1.0`); a project pins one.

```bash
make check     # course preflight of every course, course test, shellcheck, the manuals' tests
make docs      # the manuals, into build/docs
make secrets   # gitleaks and TruffleHog, before every commit
```

## License

MIT. The CIS modules cite the numbers of CIS recommendations; they are not CIS products and have no certification.
