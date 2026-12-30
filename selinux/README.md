# SELinux

What SELinux lets a service do on Enterprise Linux, for your own courses: [`selinux.star`](selinux.star).

| Function | What it does |
| --- | --- |
| `boolean` | A switch of the policy |
| `context`, `no_context` | The type of files, for a service that keeps them elsewhere than usual |
| `port`, `no_port` | The type of a port, for a service that listens elsewhere than usual |

```python
load("@git//github.com/dihedron/sidera-module-library:selinux/selinux.star@v0.17.0", "boolean", "context", "port")

context(h, "/srv/shop(/.*)?", "httpd_sys_content_t")
port(h, 8444, "http_port_t")
boolean(h, "httpd_can_network_connect", True)
```

Each change holds now and after the next start. There is nothing to turn SELinux off.

## Tests

`sidera course test selinux`

## Manual

The module's manual, [`manual.adoc`](manual.adoc), holds every function. Each release of the library attaches it as a PDF.
