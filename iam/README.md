# Identity: OpenLDAP and Keycloak

The [`openldap`](../openldap) and [`keycloak`](../keycloak) modules, applied together to one host each. Either can be left out.

```bash
sidera course apply -f fleet.star -p ldap=host:ldap1 -p keycloak=host:kc1 -p tls=pki -p domain=example.org \
  -p ldap_admin_password=env:LDAP_ADMIN -p keycloak_admin_password=env:KC_ADMIN \
  iam/main.star
```

`pki/` holds `ca.crt`, and `NAME.crt` and `NAME.key` for the two hosts. `-p realm=realms/acme.json` imports a realm export of the project, which names the directory as its user federation: the course does not connect the two. The manual shows a course of a project that loads both modules.

## Manual

The module's manual, [`manual.adoc`](manual.adoc), holds every setting and function. Each release of the library attaches it as a PDF.
