# Updates

Updates of the operating system, and the restart that some of them need: [`updates.star`](updates.star). For Debian, Ubuntu, Enterprise Linux and Alpine.

| Function | What it does |
| --- | --- |
| `pending` | Lists what has a newer version, held packages too |
| `apply` | Installs all updates, or only those for security |
| `restart_reasons`, `stale` | Why the host should restart, and which services run with old files |
| `restart` | Restarts the host if there is a reason, or else those services |

[`update.star`](update.star) is a course that does it all, some hosts at a time:

```sh
sidera course apply -f fleet.star -p hosts=group:web -p port=443 updates/update.star
```

Nothing is removed that the course does not name. An update that has begun goes on when the run is cancelled.

## Tests

`sidera course test updates`

## Manual

The module's manual, [`manual.adoc`](manual.adoc), holds every function and setting. Each release of the library attaches it as a PDF.
