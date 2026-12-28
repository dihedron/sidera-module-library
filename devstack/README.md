# DevStack

A small OpenStack cloud on one machine, to develop and test against: [DevStack](https://docs.openstack.org/devstack/latest/) with Keystone, Nova, Neutron, Glance, Cinder and Placement, all over TLS, and a project with an application credential for the tests. It comes back after a restart of the machine. It is no cloud for real work.

```bash
cp devstack/nodes.yaml nodes.yaml                                        # one machine on LXD, 16 GiB
sidera course apply -p nodes=nodes.yaml lxd-nodes/setup.star             # makes it, and fleet.star
sidera course apply -f fleet.star devstack/install.star                  # DevStack; half an hour or so
sidera course apply -p nodes=nodes.yaml -p project=devstack lxd-nodes/teardown.star   # takes it all away
```

What a client needs is then in `secrets/devstack`, which Git must ignore: `connection.json`, `credential.secret` and `ca.crt`. Any other Ubuntu 24.04 machine with nothing else on it will do too: put it in the group `devstack` of the fleet.

## Manual

The module's manual, [`manual.adoc`](manual.adoc), holds every setting and function. Each release of the library attaches it as a PDF.
