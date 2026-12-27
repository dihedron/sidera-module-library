# Identity: OpenLDAP and Keycloak

The [`openldap`](../openldap) and [`keycloak`](../keycloak) modules together, each on one host or as a cluster: the people of the directory log in to a realm of Keycloak. The [`patroni`](../patroni) module makes the database of a cluster of Keycloak, unless there is one.

```bash
sidera course apply -f fleet.star -p ldap=group:ldap -p keycloak=group:kc -p db=group:db \
  -p keycloak_url=https://id.example.org -p tls=pki -p domain=example.org -p realm=acme iam/install.star
```

`pki/` holds `ca.crt`, and `NAME.crt` and `NAME.key` for each host. The passwords come from environment variables, such as `LDAP_ADMIN` and `KC_ADMIN`, or from any other secret source: the manual lists them. `keycloak_url` is the address of your load balancer. With one host of each, `-p ldap=host:ldap1 -p keycloak=host:kc1` is enough, without `db` and `keycloak_url`.

## Manual

The module's manual, [`manual.adoc`](manual.adoc), holds every setting and function. Each release of the library attaches it as a PDF.
