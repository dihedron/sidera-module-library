# Git

A checkout of a Git repository on a host, for your own courses: [`git.star`](git.star).

```python
load("@op//service", "service")
load("@git//github.com/dihedron/sidera-module-library:git/git.star@v0.17.0", "checkout")

c = checkout(h, url = "https://github.com/example/shop.git", dest = "/srv/shop", ref = "v2.4.1", user = "shop")
if c.changed:
    service.restart(h, name = "shop", _become = True)
```

Git runs as the account that the files belong to, never as root. Changes made on the host are not lost unless the course says so. Private repositories take a token or an SSH key, and neither stays on the host.

## Tests

`sidera course test git`

## Manual

The module's manual, [`manual.adoc`](manual.adoc), holds every function. Each release of the library attaches it as a PDF.
