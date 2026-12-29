# SPIRE on virtual machines of LXD

A trust domain of [`spire`](../spire) on machines of [`lxd-nodes`](../lxd-nodes), from one YAML file and the address of an LXD API. Each agent proves **through LXD** which machine it runs in, with the plugins of [lxd-spiffe](https://github.com/dihedron/lxd-spiffe): no token and no certificate is put into a machine.

```bash
cp spire-lxd/nodes.yaml .        # the machines: change it
export URL=https://10.0.0.5:8443
sidera course apply -p url=$URL -p trust_domain=example.org spire-lxd/install.star     # machines, server, agents
sidera course apply -f fleet.star -p url=$URL spire-lxd/status.star                    # who is well, and who is who
sidera course apply -f fleet.star -p version=1.17.0 spire-lxd/upgrade.star             # the server, then agent after agent
sidera course apply -f fleet.star -p url=$URL spire-lxd/uninstall.star                 # the CA and the machines stay
sidera course apply -p url=$URL -p project=spire spire-lxd/teardown.star               # deletes the machines
```

`secrets/lxd` holds the certificate by which LXD knows sidera, and LXD's own: the manual says how to make them. `setup.star` makes the machines only. For machines that LXD has already, give `-p hosts=GROUP -p project=PROJECT` to `install.star` instead of a file.

The machine of the SPIRE Server can read and write every file of the machines with an agent, through LXD. Guard it as a CA.

## Manual

The module's manual, [`manual.adoc`](manual.adoc), holds every setting and function. Each release of the library attaches it as a PDF.
