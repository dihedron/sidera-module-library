# Firewall

What may come in to a host, for your own courses: [`firewall.star`](firewall.star). There are two ways, and a host has one of them.

| Function | What it does |
| --- | --- |
| `opened`, `closed` | One rule of the firewall that the host has already, `firewalld` or `ufw` |
| `rules`, `no_rules` | A firewall of its own with nftables, which drops all that is not listed |

```python
load("@git//github.com/dihedron/sidera-module-library:firewall/firewall.star@v0.15.0", "opened", "rules")

opened(h, port = 5432, source = "10.0.0.0/24")
rules(h, accept = [{"port": 22, "source": "10.0.0.0/8"}, {"port": 443}])
```

`rules` refuses a list that would lock sidera itself out. New rules are tried for a minute, and the host goes back by itself if sidera cannot log in. It also refuses to work beside another firewall. Ports that containers publish pass by it, so it refuses a host with such ports unless `published = True`.

## Tests

`sidera course test firewall`

## Manual

The module's manual, [`manual.adoc`](manual.adoc), holds every function. Each release of the library attaches it as a PDF.
