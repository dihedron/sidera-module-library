# CIS hardening of Rocky Linux 10

A course that hardens Rocky Linux 10 after the CIS Benchmark, server profile, level 1 or 2. It is the sister of [`cis/rocky-9`](../rocky-9), with the same structure and parameters.

The checks that score it follow the CIS Red Hat Enterprise Linux 10 Benchmark v1.0.1, so the course does too. It refuses AlmaLinux 10, whose rules another package holds.

This is not a CIS product and has no certification. It cites the numbers of the recommendations; their text is in the document that CIS publishes.

## Running it

From a clone of this library, on your fleet:

```bash
sidera course apply -f fleet.star -p level=1 cis/rocky-10/install.star   # level 1
sidera course apply -f fleet.star -p level=2 -p reboot=true cis/rocky-10/install.star   # both levels, restarting if needed
sidera course apply -f fleet.star -p level=2 cis/rocky-10/audit.star   # score, with OpenSCAP
```

For every rule of level 2:

```bash
export SUDO_PASSWORD=...                                     # at least 14 characters of 4 classes
export SUDO_HASH="$(openssl passwd -6 "$SUDO_PASSWORD")"
export ROOT_HASH="$(openssl passwd -6)"                      # it asks for the password of root
sidera course apply -f fleet.star -p level=2 -p reboot=true \
  -p disk=/dev/disk/by-id/scsi-0QEMU_QEMU_HARDDISK_lxd_data \
  -p sudo_password_hash=env:SUDO_HASH \
  -p root_password_hash=env:ROOT_HASH \
  -p journal_url=https://logs.example.com:19532 \
  -p grub_password_hash="$(cat grub.hash)" cis/rocky-10/install.star
```

The READMEs of the courses for Ubuntu 24.04 and Rocky Linux 9 explain the parameters. New here:

- `journal_url`: the systemd-journal-remote that takes the logs of the hosts. Without it they stay on the hosts, and one rule of level 1 fails. With HTTPS each host needs a certificate, where `journal-upload.conf(5)` says; the module [`certs`](../../certs) makes them. With HTTP the logs cross the network in clear.
- `containers`: at level 2 it also keeps overlayfs, which the benchmark of 10 blocks.

Try it on a copy of the host first. At level 2 a host **stops** when the disk of its audit logs is full, as CIS asks, and SSH forwarding is off.

## From a project

```python
load("@git//github.com/dihedron/sidera-module-library:cis/rocky-10/install.star@v0.13.0", "harden")

REQUIRES = requires(
    sidera = "[0.14.0,)",
    modules = {"github.com/dihedron/sidera-module-library": "[0.13.0,)"},
)
```

`sidera module lock` pins the library to a commit and a hash of its files before the first run.

## Result

RESULT

## Next to Rocky Linux 9

- **Cryptography**: the system-wide policy is `DEFAULT` with four modules that take out weak algorithms. The post-quantum key exchanges of Rocky Linux 10 stay, and come first.
- **An account** locks after five failed logins, as the benchmark says, and not after four.
- **Cockpit**, the web console, goes off at level 2, unless `keep` names it.
- **DNF** installs no weak dependencies at level 2.

It leaves the same things to people as the course for Rocky Linux 9, and says when the journal goes to no other host.

## Manual

The module's manual, [`manual.adoc`](manual.adoc), holds every setting and function. Each release of the library attaches it as a PDF.
