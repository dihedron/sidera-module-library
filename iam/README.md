# Identity: OpenLDAP and Keycloak

The [`openldap`](../openldap) and [`keycloak`](../keycloak) modules together, each on one host or as a cluster: the people of the directory log in to a realm of Keycloak. The [`patroni`](../patroni) module makes the database of a cluster of Keycloak, unless there is one.

```bash
sidera course apply -f fleet.star -p ldap=group:ldap -p keycloak=group:kc -p db=group:db \
  -p keycloak_url=https://id.example.org -p domain=example.org -p realm=acme iam/install.star
```

The certificates and the passwords that it makes are in `secrets/`, which Git must ignore: keep a copy. For yours give `-p tls=pki`, a directory with `ca.crt`, and `NAME.crt` and `NAME.key` for each host, and the passwords from any secret source: the manual lists them. `keycloak_url` is the address of your load balancer. With one host of each, `-p ldap=host:ldap1 -p keycloak=host:kc1` is enough, without `db` and `keycloak_url`.

`status.star`, `upgrade.star` and `uninstall.star` look after the whole, with the same `ldap`, `keycloak`, `db` and `domain`; `stop.star` and `rejoin.star` of each module take one host out and bring it back.

## Manual

The module's manual, [`manual.adoc`](manual.adoc), holds every setting and function. Each release of the library attaches it as a PDF.
