# Red Hat

What `dnf` and `rpm` can do on Enterprise Linux beyond installing packages, for your own courses: [`redhat.star`](redhat.star).

| Function | What it does |
| --- | --- |
| `repository`, `no_repository` | A repository with its key, and a user and password if it asks for them |
| `key`, `no_key` | A public key that `rpm` trusts |
| `lock`, `unlock` | Packages that stay at their version |
| `rpm` | A signed `.rpm` file of the project, with what it depends on |
| `stream`, `no_stream` | The stream of a `dnf` module, such as PostgreSQL 16, on Enterprise Linux 9 |

```python
load("@op//pkg", "pkg")
load("@git//github.com/dihedron/sidera-module-library:redhat/redhat.star@v0.15.0", "lock", "repository")

repository(h, name = "grafana", title = "Grafana", baseurl = "https://rpm.grafana.com", key = "keys/grafana.asc")
pkg.package(h, name = "grafana", _become = True)
lock(h, ["grafana"])
```

The key is a file of your project, and signatures cannot be turned off. [`debian`](../debian) is the same for Debian and Ubuntu.

## Tests

`sidera course test redhat`

## Manual

The module's manual, [`manual.adoc`](manual.adoc), holds every function. Each release of the library attaches it as a PDF.
