# sidera-module-library

Modules for [sidera](https://github.com/dihedron/sidera), the agentless automation engine: recipes to apply as they are, or to load into your own courses.

| Module | What it does |
| --- | --- |
| [`cis/ubuntu-24.04`](cis/ubuntu-24.04) | CIS hardening of Ubuntu 24.04, level 1 or 2, and its score with OpenSCAP |
| [`cis/rocky-9`](cis/rocky-9) | CIS hardening of Rocky Linux 9, level 1 or 2, and its score with OpenSCAP |
| [`iam`](iam) | OpenLDAP with a tree of people, groups and service accounts, and Keycloak with its realms, over TLS |
| [`openbao`](openbao) | An OpenBao cluster on Raft, over TLS: init with PGP-encrypted shares, unseal, policies, secrets engines and auth methods |
| [`patroni`](patroni) | A Patroni cluster: PostgreSQL from PGDG and etcd, over TLS |

Coming: a Kafka cluster.

## Status

0.2.0: every module declares in `TOOLS` what it runs beyond `sh` and the base tools, and what it installs (sidera's B-35); each manual lists the declarations, and `sidera module show FILE` prints one. Needs sidera 0.8 or later.

New in 0.2.0:

- `TOOLS` in every module file that runs commands or installs packages.
- Scripts that sidera cannot read are rewritten: no `eval` (OpenBao's unseal, AppArmor's patterns), no `sh -c` (the OpenSCAP scan), no `find -exec`, no `runuser` (patronictl runs as `postgres` with `_become`), no `.` of `/etc/os-release`.
- The manuals are set by aldvs 0.21.1.

Before upgrading: a project that loads the library at 0.2.0 needs sidera 0.8; its own modules need their `TOOLS` too.

Known limits: the rewritten scripts passed `course preflight`, the course tests and shellcheck; they were not applied again on a lab. 0.1.0's CIS modules were scored with OpenSCAP on sidera's lab, and iam, openbao and patroni were applied to the library's lab on 2026-12-25.

## Using a module

From a clone, on your fleet:

```bash
sidera course apply -f fleet.star -p level=1 cis/ubuntu-24.04/site.star
```

From your own project, once sidera has modules from Git (sidera 0.6):

```python
load("@git//github.com/dihedron/sidera-module-library:cis/ubuntu-24.04/site.star@v0.2.0", "harden")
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
