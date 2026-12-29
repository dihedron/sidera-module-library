# CIS hardening of Ubuntu 26.04

A course that hardens Ubuntu 26.04 after the CIS Ubuntu 26.04 LTS Benchmark v1.0.0, server profile, level 1 or 2. It is the sister of [`cis/ubuntu-24.04`](../ubuntu-24.04), with the same structure and parameters.

This is not a CIS product and has no certification. It cites the numbers of the recommendations; their text is in the document that CIS publishes.

## Running it

From a clone of this library, on your fleet:

```bash
sidera course apply -f fleet.star -p level=1 cis/ubuntu-26.04/install.star   # level 1
sidera course apply -f fleet.star -p level=2 -p reboot=true cis/ubuntu-26.04/install.star   # both levels, restarting if needed

sh cis/ubuntu-26.04/content.sh .                                             # the rules of the score, once
sidera course apply -f fleet.star -p level=2 cis/ubuntu-26.04/audit.star     # score, with OpenSCAP
```

No release of ComplianceAsCode has the CIS profile of Ubuntu 26.04 yet: 0.1.83 has a draft without rules. `content.sh` builds it from one commit of the development branch, in a container on your machine, in about a minute.

For every rule of level 2, give the hosts an empty disk and a password for `sudo`:

```bash
export SUDO_PASSWORD=...                                     # at least 14 characters of 4 classes
export SUDO_HASH="$(openssl passwd -6 "$SUDO_PASSWORD")"
sidera course apply -f fleet.star -p level=2 -p reboot=true \
  -p disk=/dev/disk/by-id/scsi-0QEMU_QEMU_HARDDISK_lxd_data \
  -p sudo_password_hash=env:SUDO_HASH \
  -p grub_password_hash="$(cat grub.hash)" cis/ubuntu-26.04/install.star
```

The README of the course for 24.04 explains the parameters. What is different here:

- `ntp`: without it the hosts keep the time servers of Ubuntu, which prove who they are (NTS), and get those of the pool next to them. With it they use only the servers that you name.
- `apt_https`: APT reads its package sources over HTTPS. If it cannot, the old sources come back and the course stops. Set `apt_https=false` for a mirror without HTTPS.

Try it on a copy of the host first. SSH forwarding is off at both levels, which ends the use of a host as a jump host. At level 2 a host **stops** when the disk of its audit logs is full, as CIS asks, and it cannot ping others.

## From a project

```python
load("@git//github.com/dihedron/sidera-module-library:cis/ubuntu-26.04/install.star@v0.13.0", "harden")

REQUIRES = requires(
    sidera = "[0.14.0,)",
    modules = {"github.com/dihedron/sidera-module-library": "[0.13.0,)"},
)
```

`sidera module lock` pins the library to a commit and a hash of its files before the first run.

## Result

Measured on 2026-12-29 on an LXD virtual machine from Canonical's cloud image (2 virtual CPUs, 2 GiB), with sidera 0.19.1, OpenSCAP 1.4.3 and the CIS profiles for Ubuntu 26.04 of ComplianceAsCode, at the commit that `content.sh` names. These profiles are a **draft**: a later one may ask for more.

| | Before | After, with all options |
| --- | --- | --- |
| Level 1 rules passed | 272 of 396 | **422 of 422** |
| Level 2 rules passed (they include level 1) | 279 of 421 | **525 of 525** |

The course leaves nothing to people then. The totals differ because some rules apply only once a package, such as `auditd`, is installed.

| | |
| --- | --- |
| First run, all options | 258 s: 108 operations changed something. The two restarts take part of it, the database of AIDE about 95 s |
| Second run | 12 s: 141 operations, 0 changes |

`simulate` before the first run fails nowhere.

## Next to Ubuntu 24.04

- **ufw** instead of nftables, as the benchmark now asks. It keeps the rules of the course and no others: a rule that somebody else added goes at the next run.
- **`sudo`** writes to the journal. sudo-rs, the `sudo` of Ubuntu 26.04, knows no log file of its own and refuses the setting that the course for 24.04 writes.
- **SSH** offers the key exchanges of OpenSSH 10.2, post-quantum algorithms first, without those that use SHA-1.
- **chrony** instead of systemd-timesyncd.
- **APT** takes only signed packages, over HTTPS; at level 2 a package no longer brings what it recommends.
- **The message of the day** is `/etc/motd`, and not the one that Ubuntu makes, which tells its version.

It leaves the same things to people as the course for 24.04.

## Manual

The module's manual, [`manual.adoc`](manual.adoc), holds every setting and function. Each release of the library attaches it as a PDF.
