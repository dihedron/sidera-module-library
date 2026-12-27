# OpenLDAP

slapd from the distribution's packages, with a configuration, a database and a service of its own, the same on Debian, Ubuntu, Rocky Linux, AlmaLinux, Alpine, FreeBSD and OpenBSD; on one host, or on two or three that replicate to each other and all accept writes. It serves `ldaps://` with certificates that it makes or is given, and can add a tree once: people, groups, and the service accounts that applications bind as. The [IAM module](../iam) loads it.

```bash
sidera course apply -f fleet.star -p domain=example.org openldap/install.star
sidera course apply -f fleet.star -p domain=example.org openldap/status.star                  # how each host is
sidera course apply -f fleet.star -p domain=example.org -p node=ldap2 openldap/stop.star      # its service stops
sidera course apply -f fleet.star -p domain=example.org -p node=ldap2 openldap/rejoin.star
sidera course apply -f fleet.star -p domain=example.org openldap/upgrade.star                 # one host at a time
sidera course apply -f fleet.star -p domain=example.org openldap/uninstall.star               # the data stay
```

The CA and the passwords, that of the administrator in `admin.password`, are in `secrets/openldap-DOMAIN`, which Git must ignore: keep a copy. For yours give `-p tls=pki`, a directory with `ca.crt`, and `NAME.crt` and `NAME.key` for each host, `-p admin_password=env:LDAP_ADMIN` and `-p replicator_password=env:LDAP_REPLICATOR`. RHEL-like hosts need `-p epel=true`, or a repository of their own with the server.

## Manual

The module's manual, [`manual.adoc`](manual.adoc), holds every setting and function. Each release of the library attaches it as a PDF.
