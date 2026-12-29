"""The machines of the library's lab (lab/README.md): the same names and
addresses as fleet.star, which up.star writes from them."""

# bao1-bao5: the OpenBao cluster, one host of each system; el1-el3: another one,
# all on Rocky Linux, two on 9 and one on 10, and a Patroni cluster; mix1-mix2: the Linux members of an
# OpenBao cluster with the three BSDs, and of an etcd and a Kafka one with
# FreeBSD (run.sh); mix1 also with FreeBSD and OpenBSD, of OpenLDAP and Keycloak; db1-db3: a Patroni cluster on three
# systems, whose PostgreSQL also serves iam1-iam3: OpenLDAP and Keycloak, each a
# cluster on three systems; iam4 and iam5: one host of each. The hosts of
# the group selinux run it enforcing (prepare.star). The image sidera-rocky10 is
# made by test/lab/rocky10.sh of sidera; it needs a larger disk than the others.
MACHINES = [
    {"name": "db1", "image": "ubuntu:26.04", "host": 11, "groups": ["db"]},
    {"name": "db2", "image": "images:debian/12/cloud", "host": 12, "groups": ["db"]},
    {"name": "db3", "image": "images:rockylinux/9/cloud", "host": 13, "groups": ["db", "selinux"]},
    {"name": "iam1", "image": "ubuntu:26.04", "host": 14, "groups": ["iam", "identity"]},
    {"name": "iam2", "image": "sidera-rocky10", "disk": "12GiB", "host": 15, "groups": ["iam", "identity", "selinux"]},
    {"name": "iam3", "image": "images:alpine/3.23/cloud", "host": 16, "groups": ["iam", "identity"]},
    {"name": "iam4", "image": "images:debian/12/cloud", "host": 17, "groups": ["iam"]},
    {"name": "iam5", "image": "ubuntu:24.04", "host": 18, "groups": ["iam"]},
    {"name": "bao1", "image": "images:rockylinux/9/cloud", "host": 21, "groups": ["bao", "selinux"]},
    {"name": "bao2", "image": "ubuntu:26.04", "host": 22, "groups": ["bao"]},
    {"name": "bao3", "image": "images:alpine/3.23/cloud", "host": 23, "groups": ["bao"]},
    {"name": "bao4", "image": "sidera-rocky10", "disk": "12GiB", "host": 24, "groups": ["bao", "selinux"]},
    {"name": "bao5", "image": "images:debian/12/cloud", "host": 25, "groups": ["bao"]},
    {"name": "el1", "image": "images:rockylinux/9/cloud", "host": 31, "groups": ["el", "selinux"]},
    {"name": "el2", "image": "images:rockylinux/9/cloud", "host": 32, "groups": ["el", "selinux"]},
    {"name": "el3", "image": "sidera-rocky10", "disk": "12GiB", "host": 33, "groups": ["el", "selinux"]},
    {"name": "mix1", "image": "images:rockylinux/9/cloud", "host": 41, "groups": ["mix", "free", "bid", "identity", "selinux"]},
    {"name": "mix2", "image": "images:alpine/3.23/cloud", "host": 42, "groups": ["mix", "free"]},
]

def lab_params(**more):
    """The parameters of the lab's courses; run.sh passes its settings."""
    return params(
        project = param.string(default = "sidera-modules-lab"),
        network = param.string(default = "sr-modlab"),
        subnet = param.string(default = "10.244.0"),  # the first three parts of a /24
        pool = param.string(default = "sidera-modules-lab"),
        pool_driver = param.string(default = "zfs"),
        storage = param.string(default = "data/sidera-modules-lab"),  # zfs: a dataset LXD makes; dir: an empty directory
        cpus = param.int(default = 2),
        memory = param.string(default = "2GiB"),
        disk = param.string(default = "8GiB"),
        **more
    )

def chosen(only):
    """The machines of the groups in only, or all of them."""
    known = {g: True for m in MACHINES for g in m["groups"]}
    for g in only:
        if g not in known:
            fail("no group %s: %s" % (g, ", ".join(sorted(known))))
    return [m for m in MACHINES if not only or any([g in only for g in m["groups"]])]
