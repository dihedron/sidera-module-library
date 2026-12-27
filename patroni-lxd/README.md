# A Patroni cluster on LXD

A PostgreSQL cluster of [`patroni`](../patroni) on machines of [`lxd-nodes`](../lxd-nodes), from one YAML file: make it, look after it, take it away. The courses are a few lines each: copy them for a project of your own.

```bash
cp patroni-lxd/nodes.yaml .                                          # the machines: change it
sidera course apply patroni-lxd/install.star                         # machines, certificates, passwords, cluster
sidera course apply -f fleet.star patroni-lxd/upgrade.star           # newer minor versions, one member at a time
sidera course apply -f fleet.star patroni-lxd/uninstall.star         # the data and the machines stay
sidera course apply -p project=pg patroni-lxd/teardown.star          # deletes the machines, with the data
```

`setup.star` makes the machines only. Day-to-day work never takes down a member that the cluster needs for its majority:

```bash
sidera course apply -f fleet.star -p project=shop patroni-lxd/status.star                    # how each member is
sidera course apply -f fleet.star -p project=shop patroni-lxd/stop-leader.star             # cuts its power
sidera course apply -f fleet.star -p project=shop -p node=pg1 patroni-lxd/restart.star     # or starts it
```

## Manual

The module's manual, [`manual.adoc`](manual.adoc), holds every setting and function, and a course for your own project. Each release of the library attaches it as a PDF.
