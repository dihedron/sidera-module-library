# Platform

What differs between the systems that the modules run on: [`platform.star`](platform.star). `platforms` asks every host what it runs and refuses the unsupported ones before anything changes; `daemon` writes a systemd unit or an OpenRC script; `running` starts the service.

| Family | Systems | Init system |
| --- | --- | --- |
| `debian` | Debian, Ubuntu | systemd |
| `redhat` | Rocky Linux, AlmaLinux | systemd |
| `alpine` | Alpine | OpenRC |

A module names the families it supports. Its own differences, such as the names of packages, are in the module.

## Manual

The module's manual, [`manual.adoc`](manual.adoc), holds every setting and function. Each release of the library attaches it as a PDF.
