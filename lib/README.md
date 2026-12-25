# lib

What the library's modules share. It is not a module: courses load the modules, and the modules load this.

- [`platform.star`](platform.star): what differs between the systems that the modules run on. `platforms` asks every host what it runs and refuses the unsupported ones before anything changes; `daemon` writes a systemd unit or an OpenRC script; `running` starts the service.

| Family | Systems | Init system |
| --- | --- | --- |
| `debian` | Debian, Ubuntu | systemd |
| `redhat` | Rocky Linux, AlmaLinux | systemd |
| `alpine` | Alpine | OpenRC |

A module names the families it supports. Its own differences, such as the names of packages, are in the module.
