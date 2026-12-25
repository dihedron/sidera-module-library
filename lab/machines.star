"""The machines of the library's lab (lab/README.md): the same names and
addresses as fleet.star, which up.star writes from them."""

# node1-node3: the OpenBao cluster and the Patroni cluster, whose ports do not
# overlap; ldap1 and kc1: the two hosts of iam. Keycloak needs Java 21, which
# Debian 12 does not have.
MACHINES = [
    {"name": "node1", "image": "images:debian/12/cloud", "host": 11, "groups": ["bao", "db"]},
    {"name": "node2", "image": "images:debian/12/cloud", "host": 12, "groups": ["bao", "db"]},
    {"name": "node3", "image": "images:debian/12/cloud", "host": 13, "groups": ["bao", "db"]},
    {"name": "ldap1", "image": "images:debian/12/cloud", "host": 14, "groups": ["iam"]},
    {"name": "kc1", "image": "ubuntu:24.04", "host": 15, "groups": ["iam"]},
]

OWNER = "user.sidera-modules-lab"

def lab_params(**more):
    """The parameters of the lab's courses; run.sh passes its settings."""
    return params(
        project = param.string(default = "sidera-modules-lab"),
        network = param.string(default = "sr-modlab"),
        subnet = param.string(default = "10.245.0"),  # the first three parts of a /24
        pool = param.string(default = "sidera-modules-lab"),
        pool_driver = param.string(default = "zfs"),
        storage = param.string(default = "data/sidera-modules-lab"),  # zfs: a dataset LXD makes; dir: an empty directory
        cpus = param.string(default = "2"),
        memory = param.string(default = "2GiB"),
        disk = param.string(default = "8GiB"),
        **more
    )
