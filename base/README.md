# Base

What nearly every host needs, for your own courses: [`base.star`](base.star).

| Function | What it does |
| --- | --- |
| `timezone` | The time zone |
| `locale` | The locales, and the one of new sessions, on Debian, Ubuntu and Enterprise Linux |
| `time_servers` | The servers that set the clock, with `chrony` or `systemd-timesyncd` |

```python
load("@git//github.com/dihedron/sidera-module-library:base/base.star@v0.16.0", "locale", "time_servers", "timezone")

timezone(h, "Europe/Rome")
locale(h, "it_IT.UTF-8", others = ["en_US.UTF-8"])
time_servers(h, ["ntp1.example.com", "ntp2.example.com"])
```

The servers given are the only ones that the host then asks, unless `keep = True`. If none of them answers, the host gets its old ones back.

## Tests

`sidera course test base`

## Manual

The module's manual, [`manual.adoc`](manual.adoc), holds every function. Each release of the library attaches it as a PDF.
