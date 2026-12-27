# Virtual machines on LXD

One YAML file describes machines; the module makes them on [LXD](https://canonical.com/lxd), waits until each accepts SSH, and gives back their hosts, for the same course or as a fleet file for later ones.

- Cloud images of Debian, Ubuntu, Rocky Linux, AlmaLinux and Alpine, with their CPUs, memory, disks, networks, accounts and packages.
- The whole file is checked before anything is made. A second run changes nothing, and a run with more nodes makes only those.
- It makes the SSH key of the project, or takes yours. The hosts are ready for use in the run that made them.
- SSH accepts only the host keys read through LXD, from the first connection.
- A machine that left the file is never deleted: `down.star` deletes those it is told, and only machines this module made.

```bash
sidera plugin install lxd@0.7.0 ./sidera-lxd    # once, from a checked release of sidera-lxd-plugin
sidera course apply -p nodes=nodes.yaml lxd-nodes/setup.star    # makes secrets/ssh and fleet.star too
sidera course apply -p project=shop -p 'delete=["web-01"]' lxd-nodes/down.star
sidera course apply -p project=shop -p node=web-01 -p state=restarted lxd-nodes/power.star
sidera course apply -p project=shop lxd-nodes/teardown.star    # everything, with the data
```

[`testdata/shop.yaml`](testdata/shop.yaml) is an example of the file.

## Manual

The module's manual, [`manual.adoc`](manual.adoc), holds every setting and function. Each release of the library attaches it as a PDF.
