# SSH

The keys of other hosts that the programs of a host trust, such as Git and `rsync`, for your own courses: [`ssh.star`](ssh.star).

```python
load("@git//github.com/dihedron/sidera-module-library:ssh/ssh.star@v0.17.0", "known_host", "no_known_host")

known_host(h, "git.example.org", ["ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINB9DezyqV6JoP48fXtKIfXLYz2q2GTrQYxw8ptXFJwx"])
no_known_host(h, "old-git.example.org", user = "backup")
```

The keys are in the course, and never fetched from the network. A key that is not in the list no longer counts.

## Tests

`sidera course test ssh`

## Manual

The module's manual, [`manual.adoc`](manual.adoc), holds every function. Each release of the library attaches it as a PDF.
