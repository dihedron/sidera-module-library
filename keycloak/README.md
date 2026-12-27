# Keycloak

[Keycloak](https://www.keycloak.org) from its release archive, checked against the SHA-256 it is given, over https only, on Ubuntu, Debian from 13 on, Rocky Linux, AlmaLinux, Alpine, FreeBSD and OpenBSD. It imports the realms it is given at the first start. The database is the embedded one, unless `db_url` names a PostgreSQL database, such as that of the [Patroni module](../patroni). On such a database, several hosts are a cluster. `federation()` lets the people of an LDAP directory log in. The [IAM module](../iam) loads it.

```bash
sidera course apply -f fleet.star -p hosts=host:kc1 -p tls=pki -p admin_password=env:KC_ADMIN keycloak/install.star
```

`pki/` holds `ca.crt`, and `NAME.crt` and `NAME.key` for each host. `-p realm=realms/acme.json` imports a realm export of the project.

## Manual

The module's manual, [`manual.adoc`](manual.adoc), holds every setting and function. Each release of the library attaches it as a PDF.
