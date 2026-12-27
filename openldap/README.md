# OpenLDAP

slapd from the distribution's packages, with a configuration, a database and a service of its own, the same on Debian, Ubuntu, Rocky Linux, AlmaLinux, Alpine, FreeBSD and OpenBSD; on one host, or on two or three that replicate to each other and all accept writes. It serves `ldaps://` with the certificates it is given, and can add a tree once: people, groups, and the service accounts that applications bind as. The [IAM module](../iam) loads it.

```bash
sidera course apply -f fleet.star -p hosts=group:ldap -p tls=pki -p domain=example.org \
  -p admin_password=env:LDAP_ADMIN -p replicator_password=env:LDAP_REPLICATOR openldap/install.star
```

`pki/` holds `ca.crt`, and `NAME.crt` and `NAME.key` for each host. One host needs no `replicator_password`. RHEL-like hosts need `-p epel=true`, or a repository of their own with the server.

## Manual

The module's manual, [`manual.adoc`](manual.adoc), holds every setting and function. Each release of the library attaches it as a PDF.
