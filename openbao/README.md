# OpenBao cluster

An [OpenBao](https://openbao.org) cluster on integrated storage (Raft), over TLS, and its management. For Debian, Ubuntu, Rocky Linux, AlmaLinux, Alpine, FreeBSD, OpenBSD and NetBSD hosts, in any mix; three or five members. The installation comes from ligo's lab, which runs single servers; the cluster and its management are new.

- Every member runs the same version, from the archive of OpenBao's release, checked against the published `checksums.txt`. A host with OpenBao from a package is refused.
- Each member joins the others with `retry_join`, trusting the cluster's CA.
- The API (8200) and the cluster port (8201) are served over TLS 1.2 or later.

## Key shares and the root token

Nothing secret is written in the clear, neither on the hosts nor in the project:

- `init` encrypts each key share for the PGP key of one holder, and the root token for one more key. It returns `bao operator init`'s JSON, which the project can keep (`local.write`). A copy stays on the first member, readable by root only.
- `unseal` takes the decrypted shares as secrets, such as `env:K1`. The shares go to OpenBao's API on standard input, never in a command line.
- `policy`, `secrets_engine` and `auth_method` take the token as a secret. Each changes only what differs.

## Running it

```bash
# 1. install, start and initialize: the encrypted result goes to openbao-init.json
sidera course apply -f fleet.star -p hosts=group:bao -p tls=pki -p pgp_keys=pgp openbao/install.star
# 2. each holder decrypts a share; then unseal and wait for the active member
sidera course apply -f fleet.star -p hosts=group:bao -p tls=pki \
  -p 'unseal_keys=["env:K1", "env:K2", "env:K3"]' openbao/install.star:open
```

- `pki/` holds `ca.crt`, and `NAME.crt` and `NAME.key` for each member. A member's certificate names its address and `127.0.0.1`.
- `pgp/` holds `root.b64` and `share-1.b64` to `share-5.b64`, each a public key made with `gpg --export KEYID | base64 -w0`.

## From a project

```python
load("@git//github.com/dihedron/sidera-module-library:openbao/cluster.star@v0.11.0",
     "auth_method", "cluster", "policy", "ready", "secrets_engine", "settings", "unseal")

REQUIRES = requires(
    sidera = "[0.13.0,)",
    modules = {"github.com/dihedron/sidera-module-library": "[0.11.0,)"},
)

def main(ctx):
    bao = [h for h in ctx.fleet.select("group:bao")]
    cluster(bao, settings(ca = ca_pem, certs = {h.name: cert_pem[h.name] for h in bao},
                          keys = {h.name: secret("file:pki/%s.key" % h.name) for h in bao}))
    unseal(bao, [secret("env:K1"), secret("env:K2"), secret("env:K3")])
    active = retry(lambda: ready(bao), attempts = 60, delay = "2s")
    token = secret("env:BAO_TOKEN")
    leader = [h for h in bao if h.name == active][0]
    secrets_engine(leader, token, "kv", "kv-v2")
    auth_method(leader, token, "approle", "approle")
    policy(leader, token, "app", local.read(src = "policies/app.hcl").out.content)
```

Certificates and policies are given as their contents, and keys, shares and tokens as secrets, not as paths: a module from Git reads files of its own repository only.

## Tests

`sidera course test openbao` covers:

- the package's hash;
- the configuration of each member and its peers;
- the restart when the configuration changes;
- init's arguments and its refusals;
- the order of the unseal;
- the active member, and a member still sealed;
- the management helpers.

Applied to the library's lab on 2026-12-26: one cluster of five systems (Rocky Linux 9, Ubuntu 24.04, Alpine 3.23, AlmaLinux 9, Debian 12) and one of three Rocky Linux 9 hosts, with SELinux enforcing; and clusters of three hosts on FreeBSD 15.2, OpenBSD 8.0 and NetBSD 11.1, of one of each, and of the three with Linux. Each failed over, came back after the restart of every host, and did not change when applied again; see the manual.

## Manual

The module's manual, [`manual.adoc`](manual.adoc), holds every setting and function. Each release of the library attaches it as a PDF.
