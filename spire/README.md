# SPIRE

A [SPIRE](https://spiffe.io) trust domain on Debian or Ubuntu hosts: one server, its agents, and the entries that give each workload its identity.

- SPIRE comes from its release, checked against the hashes in the module. The server runs as its own user.
- An agent gets the certificate of the server's CA over SSH, and never trusts the first server that answers.
- On request, SPIRE's OIDC discovery provider serves the keys with which others, such as OpenBao, check its tokens. sidera itself can sign in to OpenBao that way.
- On request, the agents know which voyage of `sidera serve` a process is, so that each voyage has an identity of its own.
- An agent proves who it is with a certificate of a CA that the course makes, or with another node attestor that a module gives. On virtual machines of LXD use [`spire-lxd`](../spire-lxd), where the proof goes through LXD.

```bash
sidera course apply -f fleet.star -p trust_domain=example.org spire/install.star
```

The host in the group `spire-server` gets the server, and those in `spire-agent` an agent. `-p entries=entries.yaml` names the workloads:

```yaml
- path: /web
  selectors: ["unix:user:www-data"]
```

[`status.star`](status.star) says how all of them are, [`upgrade.star`](upgrade.star) moves them to a newer release, and [`uninstall.star`](uninstall.star) removes them; the CA and the entries stay unless told otherwise.

## Manual

The module's manual, [`manual.adoc`](manual.adoc), holds every setting and function. Each release of the library attaches it as a PDF.
