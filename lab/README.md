# The library's lab

LXD virtual machines that `iam`, `openbao` and `patroni` are applied to for real before a release (AGENTS.md, rule 5), with sidera and its LXD plugin. The lab is a sidera project of its own: `sidera.lock` pins the plugin, and `up.star`, `down.star` and `verify.star` run here. The modules' courses run from the library's root, as a project would run them, with `-f lab/.state/fleet.star`.

| Machine | System | Address | Runs |
| --- | --- | --- | --- |
| `node1`, `node2`, `node3` | Debian 12 | 10.245.0.11 to .13 | the OpenBao cluster and the Patroni cluster |
| `ldap1` | Debian 12 | 10.245.0.14 | OpenLDAP |
| `kc1` | Ubuntu 24.04 | 10.245.0.15 | Keycloak (Java 21, which Debian 12 lacks) |

Each has 2 CPUs, 2 GiB and 8 GiB of disk, in the LXD project `sidera-modules-lab`, on the network `sr-modlab` (10.245.0.0/24) and the ZFS pool `sidera-modules-lab` (dataset `data/sidera-modules-lab`). The plugin removes only what carries the owner key `user.sidera-modules-lab`. The settings are the parameters of `machines.star`.

## Running it

```bash
SIDERA=sidera lab/run.sh up       # the machines, .state/fleet.star with their host keys, the CA, the PGP keys
SIDERA=sidera lab/run.sh apply    # patroni, openbao (init, then open with three shares), iam
SIDERA=sidera lab/run.sh verify   # each service answers, over TLS, and a KV secret reads back through vault:
SIDERA=sidera lab/run.sh again    # apply again: it fails if any operation changes something
SIDERA=sidera lab/run.sh down     # destroy the lab and .state
```

The plugin: `sidera plugin install lxd@VERSION FILE` here, with the binary of a checked release of sidera-lxd-plugin. `verify` also needs `sidera plugin install vault@VERSION FILE` in `vault/`, with sidera-vault-plugin's, and sidera 0.10.2 or later. `vault/` is a project apart because a pinned plugin starts, with its settings, on every command of its project, and OpenBao's CA and token do not exist before `apply`.

## What `.state` holds

All of it is git-ignored, readable by its owner only, and removed by `down`:

- `id_ed25519`: the key of the user `deploy`, which `run.sh` gives sidera through an `ssh-agent` of its own.
- `fleet.star`: the machines, with the host keys read through LXD's agent.
- `pki/`: a CA, and a certificate and key for each machine, valid for 30 days.
- `gnupg/` and `pgp/`: throwaway PGP keys, without passphrases, for the root token and the five key shares, and the public keys that `openbao/site.star` reads.
- `openbao-init.json`: the encrypted result of init. `run.sh` decrypts three shares and the root token into environment variables, never into files.
- `secrets.env`: the lab's passwords, random, made once so that a second apply sees the same ones. They reach sidera as `env:` references, so they never reach the logbook.
