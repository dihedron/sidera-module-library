# A Patroni cluster on LXD

Day-to-day work on a cluster of [`patroni`](../patroni) whose members are machines of [`lxd-nodes`](../lxd-nodes): who leads, a failover, a restart. It installs nothing, and never takes down a member that the cluster needs for its majority.

```bash
sidera course apply -f fleet.star -p project=shop patroni-lxd/status.star                    # how each member is
sidera course apply -f fleet.star -p project=shop patroni-lxd/stop-leader.star             # cuts its power
sidera course apply -f fleet.star -p project=shop -p node=pg1 patroni-lxd/restart.star     # or starts it
```

## Manual

The module's manual, [`manual.adoc`](manual.adoc), holds every setting and function, and a course for your own project. Each release of the library attaches it as a PDF.
