# Certificates

What a cluster needs to make its own certificates and passwords: [`certs.star`](certs.star). The CA and the passwords are files of the project, in a directory that Git ignores; each host makes its own private key, which never leaves it. [`etcd`](../etcd) and [`patroni`](../patroni) load it.

## Manual

The module's manual, [`manual.adoc`](manual.adoc), holds every setting and function. Each release of the library attaches it as a PDF.
