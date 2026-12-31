# SSH certificates

Hosts that let sidera in with an SSH certificate of a store such as OpenBao, and not with a key that lasts, for your own courses: [`sshca.star`](sshca.star).

```python
load("@git//github.com/dihedron/sidera-module-library:sshca/sshca.star@v0.19.0", "certificate_login", "no_passwords", "trust")

trust(h, ["ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINB9DezyqV6JoP48fXtKIfXLYz2q2GTrQYxw8ptXFJwx"])
certificate_login(h)
no_passwords(h)
```

`certificate_login` proves the new way in before anything is taken away: `sshd` itself has to say that a certificate did it.

## Tests

`sidera course test sshca`

## Manual

The module's manual, [`manual.adoc`](manual.adoc), holds every function. Each release of the library attaches it as a PDF.
