# identity-guard

Closes the metadata service of a cloud machine to all but a few programs, each with its user: [identity-guard](https://github.com/dihedron/identity-guard), installed and set up on Debian, Ubuntu and Enterprise Linux.

| Course | What it does |
| --- | --- |
| [`install.star`](install.star) | Installs it, copies and seals the programs, and puts the configuration into force |
| [`upgrade.star`](upgrade.star) | Brings another version; the configuration stays |
| [`status.star`](status.star) | Says what is in force on each host |
| [`uninstall.star`](uninstall.star) | Removes it, and opens what it protected |

```yaml
# guard.yaml: as in the manual of identity-guard, but src is a program of your project
destinations:
  metadata: [{proto: tcp, address: 169.254.169.254, ports: [80]}]
users:
  spire: {name: spire}
processes:
  openstack-plugin: {src: "bin/openstack-agent-plugin-{arch}"}
policies:
  - {process: openstack-plugin, user: spire, destination: metadata, action: allow}
```

```sh
sidera course apply -f fleet.star -p config=guard.yaml -p 'package=dist/identity-guard_0.1.0_linux_{arch}.{format}' identity-guard/install.star
```

Nothing is refused at first: the module sets `mode: observe` unless the file says `mode: enforce`. Look at the log of the hosts for some days before that.

For your own courses, [`guard.star`](guard.star) has the functions.

## Tests

`sidera course test identity-guard`

## Manual

The module's manual, [`manual.adoc`](manual.adoc), holds every setting and function. Each release of the library attaches it as a PDF.
