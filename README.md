<p align="center"><img src="assets/logo/sidera.svg" width="96" height="96" alt="sidera: a white four-pointed star with an S cut out of it, in a starry sky"></p>

# sidera-module-library

Modules for [sidera](https://github.com/dihedron/sidera), the agentless automation engine: recipes to apply as they are, or to load into your own courses.

| Module | What it does |
| --- | --- |
| [`base`](base) | The time zone, the locales and the time servers of a host |
| [`certs`](certs) | The certificates and passwords that a cluster makes for itself: loaded by `etcd` and `patroni` |
| [`cis/ubuntu-24.04`](cis/ubuntu-24.04) | CIS hardening of Ubuntu 24.04, level 1 or 2, and its score with OpenSCAP |
| [`cis/ubuntu-26.04`](cis/ubuntu-26.04) | CIS hardening of Ubuntu 26.04, level 1 or 2, and its score with OpenSCAP |
| [`cis/rocky-9`](cis/rocky-9) | CIS hardening of Rocky Linux 9, level 1 or 2, and its score with OpenSCAP |
| [`cis/rocky-10`](cis/rocky-10) | CIS hardening of Rocky Linux 10, level 1 or 2, and its score with OpenSCAP |
| [`debian`](debian) | Repositories with their keys, held packages, answers for debconf and `.deb` files, on Debian and Ubuntu |
| [`devstack`](devstack) | A small OpenStack cloud on one machine, with DevStack, to develop and test against |
| [`etcd`](etcd) | An etcd cluster, over mutual TLS |
| [`firewall`](firewall) | What may come in: rules of `firewalld` or `ufw`, or a firewall of its own that does not lock sidera out |
| [`git`](git) | A checkout of a Git repository on a host, at a tag, a commit or a branch |
| [`iam`](iam) | `openldap` and `keycloak` together, on one host each or as clusters: the people of the directory log in to a realm |
| [`identity-guard`](identity-guard) | Who may ask the metadata service of a cloud machine: only chosen programs of chosen users, on Debian, Ubuntu and Enterprise Linux |
| [`jobs`](jobs) | Commands that a host runs at set times, with systemd or cron |
| [`k3s`](k3s) | A cluster of k3s, which is Kubernetes in one program: install, stop and rejoin a node, upgrade, remove |
| [`kafka`](kafka) | A Kafka cluster in KRaft mode, over mutual TLS |
| [`keycloak`](keycloak) | Keycloak with its realms, over https, on one host or as a cluster |
| [`lxd-nodes`](lxd-nodes) | Virtual machines on LXD from a YAML file, with their hosts and a fleet file |
| [`openbao`](openbao) | An OpenBao cluster on Raft, over TLS: init with PGP-encrypted shares, unseal, policies, secrets engines and auth methods |
| [`openldap`](openldap) | OpenLDAP with a tree of people, groups and service accounts, over TLS, on one host or replicated |
| [`openstack-nodes`](openstack-nodes) | Servers on OpenStack from a YAML file, with their network, their hosts and a fleet file |
| [`patroni`](patroni) | A Patroni cluster: PostgreSQL from PGDG on `etcd`, over TLS, on Debian, Ubuntu, Rocky Linux and AlmaLinux hosts |
| [`patroni-lxd`](patroni-lxd) | A `patroni` cluster on machines of `lxd-nodes`, from one YAML file: make it, upgrade it, take it away |
| [`platform`](platform) | What differs between the systems, for the modules that install a service, and what the modules that make machines have in common |
| [`python-pip`](python-pip) | Virtual environments of Python, made with `pip`, with packages of exact versions |
| [`python-uv`](python-uv) | Python with `uv`: projects with a `uv.lock`, environments, tools, and other versions of Python |
| [`redhat`](redhat) | Repositories with their keys, version locks, signed `.rpm` files and streams, on Enterprise Linux |
| [`selinux`](selinux) | What SELinux lets a service do on Enterprise Linux: booleans, the types of files and of ports |
| [`spire`](spire) | A SPIRE server, its agents and the identities of workloads, on Debian and Ubuntu hosts |
| [`spire-lxd`](spire-lxd) | `spire` on virtual machines of LXD, made by `lxd-nodes`: each agent proves through LXD which machine it runs in |
| [`ssh`](ssh) | The keys of other hosts that the programs of a host trust |
| [`sshca`](sshca) | Hosts that let sidera in with SSH certificates of a store such as OpenBao, and not with a key that lasts |
| [`sudo`](sudo) | Who may run what as another user, with `sudo` or `doas`, without locking sidera out |
| [`updates`](updates) | Updates of the operating system, all or only for security, and the restart that some of them need |

## Status

0.22.0: needs sidera 0.30.0 or later for `workers` of `spire` and `spire-lxd`, 0.29.0 for `sshca`, 0.24.0 for `firewall`, 0.19.0 for `openstack-nodes`, 0.18.0 for `base`, `debian`, `devstack`, `git`, `identity-guard`, `jobs`, `k3s`, `python-pip`, `python-uv`, `redhat`, `selinux`, `ssh`, `sudo`, `updates` and the modules with the courses of a life (`certs`, `etcd`, `iam`, `kafka`, `keycloak`, `lxd-nodes`, `openbao`, `openldap`, `patroni`, `patroni-lxd`, `spire` and `spire-lxd`), 0.14.0 for the `cis` modules, and 0.13.0 for the others, 0.13.1 on OpenBSD hosts. One module installs one product, and a module for a whole service loads the others.

New in 0.22.0:

- **[`identity-guard`](identity-guard)**, a new module: closes the metadata service of a cloud machine, or other addresses, to all but chosen programs of chosen users. It installs [identity-guard](https://github.com/dihedron/identity-guard) 0.1.0 from its package, copies the programs, and writes the configuration with their checksums. It begins with a mode that only logs what would be refused.

Tested on 2027-01-02 on virtual machines of Debian 13, Ubuntu 24.04 and 26.04, Rocky Linux 8 and 10, and AlmaLinux 9. It was not run on arm64.

Before upgrading from 0.21.0: nothing to do.

New in 0.21.0:

- **[`k3s`](k3s)**, a new module: a Kubernetes cluster of k3s, with one server or with three or five and etcd, and any number of agents. It brings nodes in and takes them out, upgrades one after another, and refuses what would cost the majority. No script from the web runs: the program is compared with a hash that the module holds.

Tested on 2027-01-01 on virtual machines of Ubuntu 26.04, Debian 13, Rocky Linux 10, AlmaLinux 9 and Alpine 3.23, all in one cluster and each alone, and of Ubuntu 24.04 and Rocky Linux 9 alone. It was not run on AlmaLinux 10, nor on arm64.

Before upgrading from 0.20.0: nothing to do.

New in 0.20.0:

- **`spire` and `spire-lxd` know the voyages of `sidera serve`**: with `workers`, the SPIRE agent of each worker has sidera as an attestor, and an entry can be for one voyage and mode. It needs sidera 0.30.0, installed from its package on these hosts.

Tested on 2026-12-31 with `spire`, SPIRE 1.16.1 and two workers, on virtual machines of Ubuntu 24.04 and Debian 13. `spire-lxd` was not run with `workers`.

Before upgrading from 0.19.0: nothing to do.

New in 0.19.0:

- **[`sshca`](sshca)**, a new module: has hosts trust the SSH authority of a store such as OpenBao, tries a sign-in with a certificate, and only then turns passwords off. It needs sidera 0.29.0, and a plugin that signs, such as the [vault plugin](https://github.com/dihedron/sidera-vault-plugin/releases) 0.5.0.
- **`spire` serves the keys that check its tokens**: with `issuer` and `discovery`, one of the agents' hosts runs SPIRE's OIDC discovery provider. OpenBao can then let sidera in by who runs it, without a token on the disk. `spire-lxd` takes both too.
- **An entry of `spire` can be for one host only**, with `host`.

Tested on 2026-12-31 on virtual machines: `sshca` on Debian 13, Ubuntu 24.04 and 26.04, AlmaLinux 9, Rocky Linux 10 and Alpine 3.23, with OpenBao 2.7.1; `spire` with the provider on Ubuntu 24.04 and Debian 13. `spire-lxd` was not run with the provider.

Before upgrading from 0.18.0: nothing to do.

New in 0.18.0:

- **[`python-uv`](python-uv)**, a new module: Python with `uv`, which it installs where it is missing. It makes the environment of a project what its `uv.lock` says, installs programs for all accounts, and brings another version of Python where a course asks for one. Its `environment` takes the same arguments as that of `python-pip`.

Tested on 2026-12-30 on virtual machines of Debian 13, Ubuntu 24.04 and 26.04, AlmaLinux 9, Rocky Linux 10 and Alpine 3.23. It was not run on arm64.

Before upgrading from 0.17.1: nothing to do.

New in 0.17.1:

- **[`selinux`](selinux)**: `sidera course preflight` refused every course that loads it. `apply` did not.
- The example courses of 11 manuals say which versions of the library they work with, as sidera requires. As they were, sidera refused them.

Before upgrading from 0.17.0: nothing to do.

New in 0.17.0:

- **[`git`](git)**, a new module: a checkout of a repository at a tag, a commit or a branch, as the account that the files belong to. Changes made on the host are not lost unless the course says so. Private repositories take a token or an SSH key, and neither stays on the host.
- **[`python-pip`](python-pip)**, a new module: virtual environments with packages of exact versions, and with their hashes from a file of requirements, as `pip-compile` and `uv` write it.
- **[`ssh`](ssh)**, a new module: the keys of other hosts that the programs of a host trust.
- **[`selinux`](selinux)**, a new module: booleans, and the types of files and ports, on Enterprise Linux 9 and 10.
- **[`redhat`](redhat)**: `stream` and `no_stream`, for the streams of `dnf` modules on Enterprise Linux 9.

Tested on 2026-12-30 on virtual machines of Debian 13, Ubuntu 24.04 and 26.04, AlmaLinux 9, Rocky Linux 10 and Alpine 3.23; `selinux` on AlmaLinux 9 and Rocky Linux 10, and the streams on AlmaLinux 9. None of them was tried on the BSDs.

Before upgrading from 0.16.0: nothing to do.

New in 0.16.0:

- **[`sudo`](sudo)**, a new module: who may run what as another user, with `sudo`, `sudo-rs` or `doas`. A command is allowed with the arguments that it names, and with no others. If sidera could not become root after a change, the host undoes it within a minute.
- **[`base`](base)**, a new module: the time zone, the locales and the time servers of a host. The servers given are the only ones that the host then asks, unless `keep = True`; if none of them answers, it gets its old ones back.

Tested on 2026-12-30 on virtual machines of Debian 13, Ubuntu 24.04 and 26.04, AlmaLinux 9, Rocky Linux 10 and Alpine 3.23. `locale` is refused on Alpine, which has only parts of locales. That `noexec` keeps a command from starting others was not tried.

Before upgrading from 0.15.0: nothing to do.

New in 0.15.0, functions for the operating system, to use in your own courses:

- **[`debian`](debian) and [`redhat`](redhat)**, new modules: package repositories with their keys, packages that stay at their version, and package files of the project. A repository without a key is refused.
- **[`jobs`](jobs)**, a new module: commands that a host runs at set times, with a timer of systemd or a crontab.
- **[`firewall`](firewall)**, a new module: one rule of the `firewalld` or `ufw` that a host has, or a firewall of its own with nftables. New rules of nftables are tried for a minute, and the host goes back by itself if sidera cannot log in. This module needs sidera 0.24.0.
- **[`updates`](updates)**, a new module: updates of the operating system, all or only for security, and a restart if one of them needs it. `updates/update.star` does so for a fleet, some hosts at a time.

Tested on 2026-12-30 on virtual machines of Debian 13, Ubuntu 24.04 and 26.04, AlmaLinux 9 and Rocky Linux 10, and of Alpine 3.23 for `jobs` and `updates`: a second run changed nothing, and a removal left nothing. Hosts came back with a new kernel on Ubuntu 24.04 and 26.04 and Rocky Linux 10, and out of a lock-out by the firewall. `jobs` was not tried on the BSDs.

Before upgrading from 0.14.0: nothing to do.

New in 0.14.0:

- **[`spire`](spire)**, a new module: a [SPIRE](https://spiffe.io) server, its agents and the identities of workloads, on Debian and Ubuntu hosts. An agent proves who it is with a certificate that the course makes.
- **[`spire-lxd`](spire-lxd)**, a new module: the same on virtual machines of LXD, from one YAML file and the address of an LXD API. Each agent proves through LXD which machine it runs in, with the plugins of [lxd-spiffe](https://github.com/dihedron/lxd-spiffe).
- **[`openstack-nodes`](openstack-nodes)**, a new module: servers on OpenStack from a YAML file, with their network, their hosts and a fleet file. It needs the [openstack plugin](https://github.com/dihedron/sidera-openstack-plugin/releases) 0.1.0, and sidera 0.19.0.
- **The courses of `lxd-nodes` reach an LXD on another machine**, with `url` and `tls`. Only its functions could until now.

Before upgrading from 0.13.0: nothing to do.

New in 0.13.0:

- **[`devstack`](devstack)**, a new module: a small OpenStack cloud on one Ubuntu 24.04 machine, over TLS, to develop and test against. It comes back after a restart of the machine.
- **[`cis/ubuntu-26.04`](cis/ubuntu-26.04) and [`cis/rocky-10`](cis/rocky-10)**, new modules. Ubuntu 26.04 passes every rule of both levels, of profiles that are still a draft; Rocky Linux 10 passes all but two, which are wrong in the profile.
- **Tested on Ubuntu 26.04 and Rocky Linux 10**: `etcd`, `kafka`, `keycloak`, `openbao`, `openldap` and `patroni`, in clusters with other systems.
- `patroni` refuses certificates of your own that Python 3.13 and later do not take, before it changes a host. Ubuntu 26.04 has Python 3.14, and Patroni waited there for an etcd that it did not trust.
- `lxd-nodes/power.star` has the state `off`, which cuts the power. `stopped` and `restarted` now shut the machine down first, and so does `down.star` before it deletes a machine whose disks stay.
- **Fixed** in the `cis` modules: a `/tmp` that the system mounts in memory by itself let programs start; Rocky Linux without `tar` needed two runs; and a simulation stopped on a host without firewalld or auditd.

Before upgrading from 0.12.0:

- `lxd-nodes` and `patroni-lxd` need version 0.8.0 of the [lxd plugin](https://github.com/dihedron/sidera-lxd-plugin/releases): install it from its release first.
- `lxd-nodes/power.star -p state=stopped` cut the power until now. Give `state=off` where you want that.
- `patroni` with a CA of your own: the CA needs the extension `keyUsage` with `keyCertSign` if a host has Python 3.13 or later. The CA that the module makes has it.
- The `cis` modules remount a `/tmp` in memory with `noexec` at the next run, unless `/etc/fstab` has a line for it: the course then only says that `noexec` is missing. What starts programs from `/tmp` stops working.

New in 0.12.0, courses for the whole life of a service:

- **The courses have the same names in every module** ([design](https://github.com/dihedron/sidera/blob/main/.specs/sidera-lifecycle.md)): `setup.star` prepares machines, `install.star` installs the software, and `teardown.star` deletes the machines. `upgrade.star` moves the software to a newer version, one host at a time, and `uninstall.star` removes it: `etcd`, `iam`, `kafka`, `keycloak`, `openbao`, `openldap` and `patroni` have them.
- **`etcd`, `iam`, `kafka`, `keycloak`, `openbao`, `openldap` and `patroni` make their own certificates and passwords** with the new module `certs`, when none are given. The CAs and the passwords are in `secrets/`, which Git ignores; each host makes its own private keys, which never leave it.
- **`patroni-lxd` goes from a YAML file to a PostgreSQL cluster in one command**, and has the five courses of its life.
- A simulation of a new `etcd`, `kafka`, `keycloak`, `openbao` or `patroni` cluster ends well, where it waited for minutes and failed.
- `kafka/install.star` needs no parameters: it finds or makes the cluster's ID, and knows the hashes of 4.3.2 and 4.4.0. It refuses a release older than the installed one.
- A change to an `openbao` cluster that serves restarts one member after another, each unsealed before the next, with the key shares or by people. It sealed the whole cluster.
- `patroni`, `kafka`, `keycloak`, `openbao` and `openldap` have courses to look after a cluster: **`status.star`** says which member leads and how each one is, **`stop.star`** takes out any member or the leader (`node=leader`), handing the lead over first, and **`rejoin.star`** brings it back.
- **`keycloak/upgrade.star` replaces the release**, which a new `version` did not do. `keycloak_settings()` takes the `hostname` first and needs nothing else, `SHA256` is a table by release, and `keycloak()` returns the settings that `federation()` takes.
- etcd is 3.6.18 by default, for `etcd` and `patroni`; it was 3.6.5. The next run of `install.star` moves a cluster there, one member after another; give `version` or `etcd_version` to stay on another release.
- `etcd/install.star` refuses a version older than the installed one, or more than one minor version ahead.
- `lxd-nodes/setup.star` prepares a project from nothing but a YAML file: it makes the SSH key, the machines and `fleet.star`, whose hosts name that key. `setup()` gives the hosts to a course that goes on with them in the same run.

Before upgrading from 0.11.0:

| Before | Now |
| --- | --- |
| `lxd-nodes/main.star` | `lxd-nodes/setup.star`; without `key` it makes a key pair, `fleet` is `fleet.star` by default, and it returns the names of the machines |
| `MODULE/main.star`, every other module | `MODULE/install.star` |
| `iam`: a password left out comes from an environment variable, such as `LDAP_ADMIN` | the course makes it; give `-p ldap_admin_password=env:LDAP_ADMIN` and the others for a service that has them |
| `keycloak_settings(version = VERSION, sha256 = SHA256, ...)` | `keycloak_settings(hostname, ...)`; both can be left out |

`lxd-nodes`, `patroni-lxd`, `etcd`, `kafka`, `openbao`, `openldap`, `keycloak`, `patroni` and `iam` need sidera 0.18.0. Go on giving `tls` and the passwords to clusters that were made with them: the courses refuse to put others in their place. `teardown.star` also empties `fleet.star`, if `setup.star` wrote it for the same project.

New in 0.11.0:

- `lxd-nodes` makes the **virtual machines of a YAML file on LXD**, and gives back their hosts and a fleet file.
- The `cis` modules have `visudo` accept the file for sudo before it takes its place, and install packages together. The hosts end up as before.
- **Fixed**: the audits of `cis` reported `root_path_all_dirs` as failed since sidera 0.11.0, for a directory of sidera's own PATH. The hosts were right.

Before upgrading from 0.10.0: the `cis` modules need sidera 0.14.0. If you call the functions of their sections yourself, give them `h.as_user("root")`; `harden()` and `audit()` do it themselves.

New in 0.10.0, services on the BSDs:

- `etcd` and `kafka` run on **FreeBSD**, in clusters of it or mixed with Linux.
- `openldap`, `keycloak` and `iam` run on **FreeBSD and OpenBSD**, in clusters mixed with Linux.
- `iam` has `db_clients`, for clients of its PostgreSQL other than Keycloak, or behind NAT.
- `platform` has `places()` and `bash_scripts()`, for programs that expect the directories and the shell of Linux, and `daemon()` takes a script on OpenBSD with `process`.

Before upgrading from 0.9.0: `keycloak` and `iam` need sidera 0.13.2.

New in 0.9.0:

- `openldap` runs on **two or three hosts that replicate to each other**. A directory on one host grows by naming more hosts.
- `keycloak` runs as **a cluster** on a PostgreSQL database.
- `iam` makes both, and the PostgreSQL cluster for Keycloak, and **connects them**: the people of the directory log in to the realm that `realm` names. A second run applies a new password or host.
- `patroni` has `database()`, and a running cluster reads a new certificate or a new CIDR of `clients` at once.

Before upgrading from 0.8.0, the parameters and settings that name hosts changed:

| Before | Now |
| --- | --- |
| `openldap/main.star`, `keycloak/main.star`: `host` | `hosts` |
| `iam/main.star`: `realm`, a file | `realm_export` |
| `ldap_settings()`, `keycloak_settings()`: `cert`, `key` | `certs`, `keys`, by host name |
| `directory(h, s)`, `keycloak(h, s)` | `directory(hosts, s)`, `keycloak(hosts, s)` |

The first run restarts Keycloak on one host, which no longer opens the ports of a cluster, 7800 and 57800.

New in 0.8.0:

- `openbao` runs on **FreeBSD, OpenBSD and NetBSD**, in clusters of one system or mixed with Linux.
- `platform` writes the rc.d scripts of the three, for your own services too.

There is nothing to do before upgrading from 0.7.0.

New in 0.7.0:

- `etcd`, `openldap`, `keycloak` and `platform` are modules of their own, with their courses and manuals. `iam` loads `openldap` and `keycloak`, and `patroni` loads `etcd`.
- **etcd talks over mutual TLS**, between its members and with Patroni. It can run on other hosts than PostgreSQL's, or be one that is there already.
- `etcd/drill.star` checks an etcd cluster by stopping its leader.

Before upgrading from 0.6.0:

- **The paths changed**, with no file left at the old ones:

| Before | Now |
| --- | --- |
| `MODULE/site.star`, every module | `MODULE/main.star` |
| `iam/openldap.star` | `openldap/openldap.star` |
| `iam/keycloak.star` | `keycloak/keycloak.star` |
| `lib/platform.star` | `platform/platform.star` |

- **A Patroni cluster is moved to an etcd over TLS** by its next run, while PostgreSQL goes on serving. Automatic failover is paused for about a minute, and the cluster must be whole. The certificates of the members must serve as a server's and as a client's (`serverAuth` and `clientAuth`).
- The functions `sha256_of` and `etcdctl` of `patroni/cluster.star` are now those of `etcd/cluster.star`.

Since 0.6.0, ranges of versions are the intervals that sidera 0.13.0 reads. Since 0.5.0, every module declares the versions of sidera it works with, and `kafka` accepts a `cluster_id` that starts with `-`: 0.4.1 failed to make such a cluster.

0.4.1 drops the library's own way around a fault of `daemon_reload`, which sidera 0.10.3 fixes: with an earlier sidera, a service that takes the place of a package's one, as when OpenBao is upgraded from 0.2.0, may go on running the package's.

Since 0.4.0, every module of a service runs on Debian, Ubuntu, Rocky Linux and AlmaLinux hosts, and all but `patroni` on Alpine; a cluster can mix them.

New in 0.4.0:

- `kafka`: a cluster of three or five hosts in KRaft mode, each a broker and a controller, over mutual TLS. A change, or a new version, restarts one member after another. `topic()` creates topics, and `kafka/drill.star` checks a cluster by failing over its active controller and restarting every host.
- `patroni`: Rocky Linux and AlmaLinux hosts, next to Debian and Ubuntu ones, on x86-64 and arm64. New clusters sort text with PostgreSQL's builtin `C.UTF-8` order (`C` before version 17), so that a replica on another distribution can trust its indexes. `patroni/drill.star` checks a cluster.

Before upgrading from 0.3.0:

- **Patroni on hosts of different systems** is refused when the cluster has a database whose order of text comes from the system, such as `en_US.UTF-8`, or the C library's `C.UTF-8`, which 0.3.0 may have taken from the host. Such a cluster on Debian and Ubuntu together must move to one system, or be dumped and loaded into a new cluster. A cluster on one system and version keeps working as it is.
- **New Patroni clusters sort by code point**: `Z` comes before `a`. Name a collation in the query to sort for people.

From 0.2.0 or earlier, first follow the notes of [0.3.0](https://github.com/dihedron/sidera-module-library/releases/tag/v0.3.0): OpenBao from its package and OpenLDAP directories made by 0.2.0 are refused.

Known limits:

- `patroni` does not run on Alpine: PGDG has no packages for it.
- On the BSDs, `openbao` runs on all three, `etcd` and `kafka` on FreeBSD, `openldap` and `keycloak` on FreeBSD and OpenBSD, and `patroni` on none. On OpenBSD and NetBSD, nothing starts a service again if it ends by itself.
- Keycloak on OpenBSD needs the X11 file sets of the system, as its Java does.
- In `kafka`, a certificate of the CA gives every right: there are no ACLs. Give Kafka a CA of its own. Members cannot be added or removed.
- arm64 is supported by the modules of services, but the lab has only tested x86-64.
- On Alpine, FreeBSD and NetBSD, nothing rotates the services' logs.

Tested on the library's lab on 2026-12-26 and 27, with SELinux enforcing on Rocky Linux and AlmaLinux: Kafka and OpenBao on five systems in one cluster and on three Rocky Linux hosts; OpenBao on FreeBSD 15.2, OpenBSD 8.0 and NetBSD 11.1, alone and with Linux; etcd and Kafka on three FreeBSD hosts, and on one with Rocky Linux and Alpine; Patroni on Ubuntu, Debian and Rocky Linux in one cluster and on three Rocky Linux hosts; OpenLDAP and Keycloak across Linux systems, and on Rocky Linux, FreeBSD and OpenBSD together. Each cluster failed over and came back after the restart of every host, Kafka was upgraded from 4.3.2 to 4.4.0 without losing a record, and a second run changed nothing. On 2026-12-27, all the clusters of Linux systems were made again with 0.11.0 on sidera 0.15.0, on machines that `lxd-nodes` makes, with the same result. The CIS modules were applied again with sidera 0.14.0, on current cloud images, and a second run changed nothing. On the night of 2026-12-28, every cluster of the lab was made again with 0.12.0 on sidera 0.18.0 and etcd 3.6.18, on Linux and on the BSDs: a second run changed nothing, and each failed over and came back after the restart of every host. The CIS modules were not applied again. On the night of 2026-12-29, the clusters of Linux systems were made again on sidera 0.19.1, with Ubuntu 26.04 and Rocky Linux 10 among their hosts: the same result, but for OpenLDAP and Keycloak, whose hosts were not restarted: their services were stopped on one host and started again. The four CIS modules were applied and scored. The BSDs and AlmaLinux were not tried again.

## Using a module

From a clone, on your fleet:

```bash
sidera course apply -f fleet.star -p level=1 cis/ubuntu-24.04/install.star
```

From your own project:

```python
load("@git//github.com/dihedron/sidera-module-library:cis/ubuntu-24.04/install.star@v0.14.0", "harden")

REQUIRES = requires(
    sidera = "[0.14.0,)",
    modules = {"github.com/dihedron/sidera-module-library": "[0.14.0,)"},
)
```

`sidera module lock` pins the library to a commit and a hash of its files, and every run checks them: nothing changes under you until you run `sidera module lock --update`.

## How the library is built

- Each module is a directory. Paths in loads and in `src` start at the root of the library: `load("//cis/ubuntu-24.04/rules/common.star", ...)`, `src = "cis/ubuntu-24.04/rules/setup_modules.sh"`.
- A module's scripts are POSIX `sh`, next to the code that runs them, and pass `shellcheck -s sh`.
- Every module that a project can load or apply says in `REQUIRES` which versions of sidera it works with. Raise the lower bound when a module needs a newer one.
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
