# The library's lab

LXD virtual machines that the modules of services (`etcd`, `iam`, `kafka`, `openbao`, `openldap`, `patroni`) are applied to for real before a release (AGENTS.md, rule 5), with sidera and its LXD plugin. The lab is a sidera project of its own: `sidera.lock` pins the plugin, and `up.star`, `down.star` and `verify.star` run here. The modules' courses run from the library's root, as a project would run them, with `-f lab/.state/fleet.star`.

| Machine | System | Address | Runs |
| --- | --- | --- | --- |
| `db1`, `db2`, `db3` | Ubuntu 24.04, Debian 12, Rocky Linux 9 | 10.245.0.11 to .13 | a Patroni cluster on three systems |
| `iam1` to `iam4` | Ubuntu 24.04, Rocky Linux 9, Alpine 3.23, Debian 12 | 10.245.0.14 to .17 | OpenLDAP on each, and Keycloak on all but Debian 12 (it lacks Java 21), with the people of another host's OpenLDAP |
| `bao1` to `bao5` | Rocky Linux 9, Ubuntu 24.04, Alpine 3.23, AlmaLinux 9, Debian 12 | 10.245.0.21 to .25 | an OpenBao, an etcd and a Kafka cluster on five systems |
| `el1`, `el2`, `el3` | Rocky Linux 9 | 10.245.0.31 to .33 | a Patroni, an OpenBao and a Kafka cluster on Rocky Linux |

`LAB_GROUPS` builds and tests a part of it: `LAB_GROUPS="db"` is Patroni on three systems only; the groups are `db`, `iam`, `bao` and `el`. Rocky Linux and AlmaLinux run SELinux enforcing, which `prepare.star` sets up, as the images come without it.

Each has 2 CPUs, 2 GiB and 8 GiB of disk, in the LXD project `sidera-modules-lab`, on the network `sr-modlab` (10.245.0.0/24) and the ZFS pool `sidera-modules-lab` (dataset `data/sidera-modules-lab`). The plugin removes only what carries the owner key `user.sidera-modules-lab`. The settings are the parameters of `machines.star`.

## Running it

```bash
SIDERA=sidera lab/run.sh up       # the machines, .state/fleet.star with their host keys, the CA, the PGP keys
SIDERA=sidera lab/run.sh apply    # patroni, etcd, openbao (init, then open with three shares), kafka, iam
SIDERA=sidera lab/run.sh verify   # each service answers, over TLS, and a KV secret reads back through vault:
SIDERA=sidera lab/run.sh again    # apply again: it fails if any operation changes something
SIDERA=sidera lab/run.sh failover # each cluster of Patroni, etcd, Kafka and OpenBao loses its leader, then every host restarts
SIDERA=sidera lab/run.sh down     # destroy the lab and .state
```

The plugin: `sidera plugin install lxd@VERSION FILE` here, with the binary of a checked release of sidera-lxd-plugin. `verify` also needs `sidera plugin install vault@VERSION FILE` in `vault/`, with sidera-vault-plugin's, and sidera 0.13.0 or later. `vault/` is a project apart because a pinned plugin starts, with its settings, on every command of its project, and OpenBao's CA and token do not exist before `apply`.

## What `.state` holds

All of it is git-ignored, readable by its owner only, and removed by `down`:

- `id_ed25519`: the key of the user `deploy`, which `run.sh` gives sidera through an `ssh-agent` of its own.
- `fleet.star`: the machines, with the host keys read through LXD's agent.
- `pki/`: a CA, and a certificate and key for each machine, valid for 30 days.
- `gnupg/` and `pgp/`: throwaway PGP keys, without passphrases, for the root token and the five key shares, and the public keys that `openbao/main.star` reads.
- `bao-init.json`, `el-init.json`: the encrypted results of init. `run.sh` decrypts three shares and the root token into environment variables, never into files.
- `secrets.env`: the lab's passwords, random, made once so that a second apply sees the same ones. They reach sidera as `env:` references, so they never reach the logbook.
