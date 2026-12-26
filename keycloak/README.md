# Keycloak

[Keycloak](https://www.keycloak.org) from its release archive, checked against the SHA-256 it is given, over https only, on Ubuntu, Debian from 13 on, Rocky Linux, AlmaLinux and Alpine. It imports the realms it is given at the first start. The database is the embedded one, unless `db_url` names a PostgreSQL database, such as that of the [Patroni module](../patroni). The [IAM module](../iam) loads it.

```bash
sidera course apply -f fleet.star -p host=host:kc1 -p tls=pki -p admin_password=env:KC_ADMIN keycloak/main.star
```

`pki/` holds `ca.crt`, `kc1.crt` and `kc1.key`. `-p realm=realms/acme.json` imports a realm export of the project.

## Manual

The module's manual, [`manual.adoc`](manual.adoc), holds every setting and function. Each release of the library attaches it as a PDF.
