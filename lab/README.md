# The library's lab

LXD virtual machines that the modules of services (`etcd`, `iam`, `kafka`, `openbao`, `openldap`, `patroni`) are applied to for real before a release (AGENTS.md, rule 5), with sidera and its LXD plugin. The lab is a sidera project of its own: `sidera.lock` pins the plugin, and `verify.star` and the others run here. `up.star` and `down.star` use the module `lxd-nodes`, which so has its own proof on every run: `run.sh` lays out a project with a copy of it in `.state/nodes`. The modules' courses run from the library's root, as a project would run them, with `-f lab/.state/fleet.star`.

| Machine | System | Address | Runs |
| --- | --- | --- | --- |
| `db1`, `db2`, `db3` | Ubuntu 26.04, Debian 12, Rocky Linux 9 | 10.244.0.11 to .13 | a Patroni cluster on three systems |
| `iam1`, `iam2`, `iam3` | Ubuntu 26.04, Rocky Linux 10, Alpine 3.23 | 10.244.0.14 to .16 | OpenLDAP and Keycloak, each a cluster on three systems, with the PostgreSQL of `db1` to `db3` |
| `iam4`, `iam5` | Debian 12, Ubuntu 24.04 | 10.244.0.17 and .18 | one OpenLDAP and one Keycloak with its embedded database |
| `bao1` to `bao5` | Rocky Linux 9, Ubuntu 26.04, Alpine 3.23, Rocky Linux 10, Debian 12 | 10.244.0.21 to .25 | an OpenBao, an etcd and a Kafka cluster on five systems |
| `el1`, `el2`, `el3` | Rocky Linux 9, 9 and 10 | 10.244.0.31 to .33 | a Patroni, an OpenBao and a Kafka cluster on Rocky Linux |
| `mix1`, `mix2` | Rocky Linux 9, Alpine 3.23 | 10.244.0.41 and .42 | an OpenBao cluster together with the three BSDs, and an etcd and a Kafka cluster with `freebsd` (`mix`); `mix1` alone, OpenLDAP and Keycloak with `freebsd` and `openbsd` (`bid`) |
| `freebsd`, `openbsd`, `netbsd` | FreeBSD 15.2, OpenBSD 8.0, NetBSD 11.1 | 10.243.0.11 to .13 | an OpenBao cluster, of the three alone (`bsd`) or with `mix1` and `mix2` (`mix`) |

`LAB_GROUPS` builds and tests a part of it: `LAB_GROUPS="db"` is Patroni on three systems only; the groups are `db`, `iam` (which needs `db`), `bao` and `el`, and three that are built only when named, `bsd`, `mix` and `bid` (which needs `db`). Rocky Linux runs SELinux enforcing, which `prepare.star` sets up, as the images of version 9 come without it.

Each has 2 CPUs, 2 GiB and 8 GiB of disk (12 GiB on Rocky Linux 10), in the LXD project `sidera-modules-lab`, on the network `sr-modlab` (10.244.0.0/24) and the ZFS pool `sidera-modules-lab` (dataset `data/sidera-modules-lab`). The plugin removes only what carries the owner key `user.sidera-lxd-nodes`. The settings are the parameters of `machines.star`.

## Running it

`bao4` and `el3` come from the image `sidera-rocky10`, as LXD's image server has no virtual machine of Enterprise Linux 10. Make it once, with `test/lab/rocky10.sh` of the sidera repository; `up` says so if it is missing.

```bash
SIDERA=sidera lab/run.sh up       # the machines, .state/fleet.star with their host keys, the CA, the PGP keys
SIDERA=sidera lab/run.sh apply    # patroni, etcd, openbao (init, then open with three shares), kafka, iam
SIDERA=sidera lab/run.sh verify   # each service answers, over TLS, and a KV secret reads back through vault:
SIDERA=sidera lab/run.sh again    # apply again: it fails if any operation changes something
SIDERA=sidera lab/run.sh failover # each cluster of Patroni, etcd, Kafka and OpenBao loses its leader, then every host restarts; alice changes her password while a host of OpenLDAP and Keycloak is down
SIDERA=sidera lab/run.sh down     # destroy the lab and .state
```

The plugin: `sidera plugin install lxd@VERSION FILE` here, with the binary of a checked release of sidera-lxd-plugin. `verify` also needs `sidera plugin install vault@VERSION FILE` in `vault/`, with sidera-vault-plugin's, and sidera 0.14.0 or later. `vault/` is a project apart because a pinned plugin starts, with its settings, on every command of its project, and OpenBao's CA and token do not exist before `apply`.

## The BSDs

LXD's plugin does not make their machines, as LXD has no agent for a BSD: they are those of the engine's own lab, in a checkout of sidera. `LAB_BSD` names its state directory. `bsd`, `mix` and `bid` take the same machines, so run one at a time, with `lab.sh reset` in between. `bid` puts Keycloak on two of them: give `freebsd` and `openbsd` 2 GiB of memory each first, and stop them for it with `lxc stop`, without `-f`: FreeBSD without a clean shutdown can lose its `resolv.conf`. The two networks reach each other through NAT, which etcd's members refuse, so `mix` gives `freebsd` a second network card, 10.244.0.51.

```bash
../sidera/test/lab/bsd/lab.sh reset
export LAB_BSD=$PWD/../sidera/test/lab/bsd/.state LAB_GROUPS=bsd
lab/run.sh up # then apply, verify, again and failover
```

`down` leaves them to `lab.sh down`.

## What `.state` holds

All of it is git-ignored, readable by its owner only, and removed by `down`:

- `id_ed25519`: the key of the user `deploy`, which `run.sh` gives sidera through an `ssh-agent` of its own. `id_ed25519.bsd` is that of the BSDs.
- `fleet.star`: the machines, with the host keys read through LXD's agent.
- `nodes/`: the project of `up.star` and `down.star`.
- `pki/`: a CA, and a certificate and key for each machine, valid for 30 days.
- `gnupg/` and `pgp/`: throwaway PGP keys, without passphrases, for the root token and the five key shares, and the public keys that `openbao/install.star` reads.
- `bao-init.json`, `el-init.json`: the encrypted results of init. `run.sh` decrypts three shares and the root token into environment variables, never into files.
- `secrets.env`: the lab's passwords, random, made once so that a second apply sees the same ones. They reach sidera as `env:` references, so they never reach the logbook.
