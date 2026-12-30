# Python with pip

Virtual environments of Python with the packages of an application, for your own courses: [`pip.star`](pip.star).

```python
load("@git//github.com/dihedron/sidera-module-library:python-pip/pip.star@v0.17.0", "environment")

environment(h, path = "/srv/shop/venv", user = "shop", requirements = "shop/requirements.txt")
```

Every package has an exact version, and in a file of requirements its hash. `pip` runs as the account that the environment belongs to, never as root. Packages that are no longer asked for are removed.

## Tests

`sidera course test python-pip`

## Manual

The module's manual, [`manual.adoc`](manual.adoc), holds every function. Each release of the library attaches it as a PDF.
