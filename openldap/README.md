# OpenLDAP

slapd from the distribution's packages, with a configuration, a database and a service of its own, the same on Debian, Ubuntu, Rocky Linux, AlmaLinux and Alpine. It serves `ldaps://` with the certificate it is given, and can add a tree once: people, groups, and the service accounts that applications bind as. The [IAM module](../iam) loads it.

```bash
sidera course apply -f fleet.star -p host=host:ldap1 -p tls=pki -p domain=example.org \
  -p admin_password=env:LDAP_ADMIN openldap/main.star
```

`pki/` holds `ca.crt`, `ldap1.crt` and `ldap1.key`. RHEL-like hosts need `-p epel=true`, or a repository of their own with the server.

## Manual

The module's manual, [`manual.adoc`](manual.adoc), holds every setting and function. Each release of the library attaches it as a PDF.
