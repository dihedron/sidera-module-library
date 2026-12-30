# Sudo

Who may run what as another user, with `sudo`, `sudo-rs` or `doas`, for your own courses: [`sudo.star`](sudo.star).

```python
load("@git//github.com/dihedron/sidera-module-library:sudo/sudo.star@v0.16.0", "no_rule", "rule")

rule(h, name = "deploy", users = ["deploy"], commands = ["/usr/bin/systemctl restart shop"], password = False)
no_rule(h, name = "old-deploy")
```

A rule allows a command with the arguments that it names, and with no others. The module refuses a command that somebody else than root can change. If sidera could not become root after a change, the host undoes it within a minute.

## Tests

`sidera course test sudo`

## Manual

The module's manual, [`manual.adoc`](manual.adoc), holds every function. Each release of the library attaches it as a PDF.
