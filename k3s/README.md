# k3s cluster

[k3s](https://k3s.io), Kubernetes in one program, on one, three or five servers and any number of agents: Debian, Ubuntu, Rocky Linux, AlmaLinux and Alpine, in any mix.

- One server keeps its data in SQLite. Three or five have the etcd that is part of k3s, and go on when one is lost.
- The program is the file of the release, checked against a hash that the module holds. No script from the web runs.
- Agents get a token of their own, never that of the servers, and a node checks the CA of the cluster before it says its token.
- A change restarts one node after another, and the containers go on.
- With SELinux enforcing, which stays on.

```bash
sidera course apply -f fleet.star k3s/install.star
sidera course apply -f fleet.star k3s/status.star
```

The servers are the group `k3s-server` and the agents `k3s-agent`. The tokens are in `secrets/k3s-k3s/`, which Git ignores: keep a copy, as no snapshot can be restored without them.

| Course | |
| --- | --- |
| [`install.star`](install.star) | Makes the cluster, or brings it to other settings or more hosts |
| [`status.star`](status.star) | The nodes, etcd, the newest snapshots and when certificates end |
| [`stop.star`](stop.star), [`rejoin.star`](rejoin.star) | Take a node out for a while, and back |
| [`upgrade.star`](upgrade.star) | A newer release, one node after another |
| [`remove.star`](remove.star) | Takes a node out for good, also one that is dead |
| [`uninstall.star`](uninstall.star) | Removes k3s; the data stay unless told otherwise |

What runs in the cluster is not the module's business.

## Manual

The module's manual, [`manual.adoc`](manual.adoc), holds every setting and function, the ports for the firewall, and how to restore a snapshot. Each release of the library attaches it as a PDF.
