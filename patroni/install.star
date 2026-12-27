r"""Makes a PostgreSQL cluster with Patroni on the hosts of the fleet.

  sidera course apply -f fleet.star -p hosts=group:db patroni/install.star

It makes the certificates and the passwords: the CAs and the passwords are in
secrets/patroni-SCOPE and secrets/etcd-SCOPE, and each host keeps keys of its own.
To give yours instead:

  sidera course apply -f fleet.star -p tls=pki -p postgres_password=env:PG_PASSWORD \
      -p replicator_password=env:REPL_PASSWORD patroni/install.star

pki is a directory of the project with ca.crt, and NAME.crt and NAME.key for each
host, those of etcd_hosts too. A second run changes nothing. cluster.star
does the work.
"""

load("@op//local", "local")
load("//patroni/cluster.star", "PGDG_FINGERPRINT", "cluster", "settings")

REQUIRES = requires(sidera = "[0.18.0,)")

# What a password parameter has when none is given: it names no file.
MADE = "file:made-by-the-course"

PARAMS = params(
    hosts = param.string(default = "group:db", doc = "the members: 3 or 5 hosts; the first bootstraps"),
    tls = param.string(default = "", doc = "directory of the project with ca.crt, NAME.crt and NAME.key; empty: the course makes them"),
    secrets = param.string(default = "secrets", doc = "the directory of the project for what the course makes"),
    postgres_password = param.secret(default = MADE, doc = "password of the superuser postgres; left out: one is made"),
    replicator_password = param.secret(default = MADE, doc = "password of the replication user; left out: one is made"),
    scope = param.string(default = "pg", doc = "the name of the cluster"),
    pg_major = param.string(default = "17", doc = "PostgreSQL's major version"),
    patroni_version = param.string(default = "", doc = "Patroni's version; empty for PGDG's latest"),
    etcd_version = param.string(default = "3.6.18", doc = "etcd's version"),
    pgdg_fingerprint = param.string(default = PGDG_FINGERPRINT, doc = "fingerprint of the signing key of PGDG's apt repository"),
    pgdg_yum_fingerprint = param.string(default = "", doc = "fingerprint of the signing key of PGDG's yum repositories; empty: the pinned one"),
    etcd_hosts = param.string(default = "", doc = "where to install etcd: 1, 3 or 5 hosts; empty: the members"),
    clients = param.list(of = "string", default = [], doc = "CIDRs that may connect, besides the members"),
)

def main(ctx):
    """Makes the cluster, or brings it to the parameters.

    Returns:
      string: the name of the leader, once every other member streams from it.

    Fails:
      As cluster() of cluster.star.
    """
    p = ctx.params
    hosts = [h for h in ctx.fleet.select(p.hosts)]
    etcd_hosts = [h for h in ctx.fleet.select(p.etcd_hosts)] if p.etcd_hosts else []
    certified = {h.name: True for h in hosts + etcd_hosts}
    read = lambda f: local.read(src = p.tls + "/" + f).out.content
    # The keys go as references: only the operation that writes one reads its file.
    given = dict(
        ca = read("ca.crt"),
        certs = {n: read(n + ".crt") for n in certified},
        keys = {n: secret("file:%s/%s.key" % (p.tls, n)) for n in certified},
    ) if p.tls else {}
    given_password = lambda s: None if s.ref == MADE else s
    return cluster(hosts, settings(
        postgres_password = given_password(p.postgres_password),
        replicator_password = given_password(p.replicator_password),
        secrets = p.secrets,
        scope = p.scope, pg_major = p.pg_major, patroni_version = p.patroni_version,
        etcd_version = p.etcd_version, etcd_hosts = etcd_hosts, pgdg_fingerprint = p.pgdg_fingerprint,
        pgdg_yum_fingerprint = p.pgdg_yum_fingerprint, clients = p.clients, **given
    ))
