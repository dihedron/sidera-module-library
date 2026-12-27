"""Removes OpenLDAP's server; the data stay unless told otherwise.

  sidera course apply -f fleet.star -p domain=example.org openldap/uninstall.star

openldap/install.star makes the same directory again of the data that stay.
"""

load("//openldap/ops.star", "uninstall")

REQUIRES = requires(sidera = "[0.18.0,)")

PARAMS = params(
    hosts = param.string(default = "group:ldap", doc = "all the hosts of the directory"),
    domain = param.string(doc = "the DNS domain of the directory"),
    data = param.bool(default = False, doc = "delete the database, the settings, the certificates and the keys on the hosts too, for good"),
    confirm = param.string(default = "", doc = "with data: the domain"),
)

def main(ctx):
    """Removes the software from every host.

    Fails:
      When data is asked for without the domain in confirm; nothing is changed then.
    """
    p = ctx.params
    uninstall([h for h in ctx.fleet.select(p.hosts)], p.domain, data = p.data, confirm = p.confirm)
