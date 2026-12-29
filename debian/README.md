# Debian

What `apt` can do on Debian and Ubuntu beyond installing packages, for your own courses: [`debian.star`](debian.star).

| Function | What it does |
| --- | --- |
| `repository`, `no_repository` | A repository with its key, and a user and password if it asks for them |
| `hold`, `unhold` | Packages that stay as they are |
| `answers` | Answers to the questions that a package asks when it is installed |
| `deb` | A `.deb` file of the project, with what it depends on |
| `autoremove` | Removes the packages that nothing needs any more |

```python
load("@op//pkg", "pkg")
load("@git//github.com/dihedron/sidera-module-library:debian/debian.star@v0.15.0", "hold", "repository")

repository(h, name = "postgresql", uris = ["https://apt.postgresql.org/pub/repos/apt"], suites = ["trixie-pgdg"], key = "keys/postgresql.asc")
pkg.package(h, name = "postgresql-17", _become = True)
hold(h, ["postgresql-17"])
```

The key is a file of your project, and signatures cannot be turned off. [`redhat`](../redhat) is the same for Enterprise Linux.

## Tests

`sidera course test debian`

## Manual

The module's manual, [`manual.adoc`](manual.adoc), holds every function. Each release of the library attaches it as a PDF.
