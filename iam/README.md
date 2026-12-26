# Identity: OpenLDAP and Keycloak

Two modules, used together or apart. Both are for Debian, Ubuntu, Rocky Linux, AlmaLinux and Alpine hosts, which may differ, but for Keycloak on Debian 12, which has no Java 21.

- **[`openldap.star`](openldap.star)** installs slapd from the distribution's packages, with a configuration, a database and a service of its own, the same on every system, and serves `ldaps://` with the certificate it is given. It can add a tree once: `ou=people`, `ou=groups` and `ou=services`, with people (inetOrgPerson), groups (groupOfNames) and the service accounts applications bind as. `tree()` builds the LDIF, as a secret when it holds passwords.
- **[`keycloak.star`](keycloak.star)** installs Keycloak from its release archive, checked against the SHA-256 it is given. It runs Keycloak as the `keycloak` user over https only, with its own certificate, and imports the realms it is given at the first start. Readiness is checked on the management port. The database is the embedded one, unless `db_url` names a PostgreSQL database, such as the [Patroni cluster](../patroni) of this library.

Keycloak imports a realm only if the realm does not exist yet. With the embedded database, `reimport = True` wipes the database when a realm or the server's settings change, so that the realms are imported again. That deletes every change made in Keycloak since, so it is off by default.

## Running it

```bash
sidera course apply -f fleet.star -p ldap=host:ldap1 -p keycloak=host:kc1 -p tls=pki -p domain=example.org \
  -p ldap_admin_password=env:LDAP_ADMIN -p keycloak_admin_password=env:KC_ADMIN \
  iam/site.star
```

`pki/` holds `ca.crt`, and `NAME.crt` and `NAME.key` for the two hosts. `-p realm=realms/acme.json` imports a realm export of the project. `sidera course preflight iam/site.star` lists the other parameters, such as `keycloak_version` and its `keycloak_sha256`.

## From a project

```python
load("@git//github.com/dihedron/sidera-module-library:iam/openldap.star@v0.6.0", "base_of", "directory", "ldap_settings", "tree")
load("@git//github.com/dihedron/sidera-module-library:iam/keycloak.star@v0.6.0", "keycloak", "keycloak_settings")

REQUIRES = requires(
    sidera = "[0.13.0,)",
    modules = {"github.com/dihedron/sidera-module-library": "[0.6.0,)"},
)

def main(ctx):
    base = base_of("example.org")
    directory(ldap_host, ldap_settings(
        domain = "example.org", admin_password = secret("vault:ldap/admin"),
        ca = ca_pem, cert = ldap_cert_pem, key = secret("vault:pki/ldap"),
        tree = tree(base,
            people = {"alice": secret("vault:ldap/alice")},
            groups = {"admins": ["alice"]},
            services = {"keycloak": secret("vault:ldap/keycloak")}),
    ))
    keycloak(kc_host, keycloak_settings(
        version = "26.8.4", sha256 = "2668ac3b86df262d3ee1356ab90610606d2648ef7f0cce7b718d62be52e9f9cd",
        admin_password = secret("vault:kc/admin"), cert = kc_cert_pem, key = secret("vault:pki/kc"), ca = ca_pem,
        hostname = "https://id.example.org", realms = {"acme": local.read(src = "realms/acme.json").out.content},
    ))
```

Certificates and realms are given as their contents, and keys and passwords as secrets, not as paths: a module from Git reads files of its own repository only.

## Tests

`sidera course test iam` covers:

- the base DN;
- the LDIF of a tree, and its refusals;
- the order of slapd's set-up, and its files;
- Keycloak's download, unit and realms;
- the reimport, which runs only when asked;
- the database settings.

Applied to the library's lab on 2026-12-26: OpenLDAP on Ubuntu 24.04, Rocky Linux 9, Alpine 3.23 and Debian 12, and Keycloak on the first three, each with the people of another system's OpenLDAP. A second run changed nothing, and everything came back after a restart; see the manual.

## Manual

The module's manual, [`manual.adoc`](manual.adoc), holds every setting and function. Each release of the library attaches it as a PDF.
