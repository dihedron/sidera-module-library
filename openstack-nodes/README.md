# Servers on OpenStack

One YAML file describes servers; the module makes them in a project of an [OpenStack](https://www.openstack.org) cloud, waits until each accepts SSH, and gives back their hosts, for the same course or as a fleet file for later ones.

- Cloud images of Linux systems, with their flavor, disks, floating IPs, accounts and packages; the network and its router too, if you like.
- The whole file is checked before anything is made. A second run changes nothing, and a run with more nodes makes only those.
- It makes the SSH key of the project, or takes yours. The hosts are ready for use in the run that made them, directly or through a jump host.
- SSH accepts only the host keys read through the API, from the first connection, and only from the networks that the file names.
- A server that left the file is never deleted: `down.star` deletes those it is told, and only servers this file made.

```bash
sidera plugin install openstack@0.1.0 ./sidera-openstack    # once, from a checked release of sidera-openstack-plugin
sidera course apply -p nodes=nodes.yaml openstack-nodes/setup.star    # makes secrets/ssh and fleet.star too
sidera course apply -p 'delete=["web-01"]' openstack-nodes/down.star
sidera course apply -p node=web-01 -p state=restarted openstack-nodes/power.star
sidera course apply -p project=shop openstack-nodes/teardown.star    # everything, with the data
```

[`testdata/shop.yaml`](testdata/shop.yaml) is an example of the file.

## Manual

The module's manual, [`manual.adoc`](manual.adoc), holds every setting and function. Each release of the library attaches it as a PDF.
