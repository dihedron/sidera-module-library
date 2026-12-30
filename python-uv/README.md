# Python with uv

Projects with a `uv.lock`, virtual environments and programs written in Python, with [uv](https://docs.astral.sh/uv/), for your own courses: [`uv.star`](uv.star).

| Function | What it does |
| --- | --- |
| `project` | The environment of a project is what its `uv.lock` says |
| `environment` | An environment from a file of requirements or a list, as in [`python-pip`](../python-pip) |
| `tool`, `no_tool` | A program written in Python, for all accounts |
| `uv` | uv itself; the others install it if it is missing |

```python
load("@git//github.com/dihedron/sidera-module-library:python-uv/uv.star@v0.18.0", "project", "tool")

project(h, path = "/srv/shop", user = "shop", python = "3.13")
tool(h, "httpie", "3.2.4")
```

If the host does not have the version of Python that `python` names, uv downloads it. The updates of the operating system do not reach that one.

## Tests

`sidera course test python-uv`

## Manual

The module's manual, [`manual.adoc`](manual.adoc), holds every function. Each release of the library attaches it as a PDF.
