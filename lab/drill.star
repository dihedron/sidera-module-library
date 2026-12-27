"""The drill of OpenLDAP and Keycloak as clusters: one host loses both,
alice changes her password on another one and logs in with it on each that is
left; the host comes back, and knows the new password. Then she takes her old
one back, there."""

load("@op//cmd", "cmd")
load("@op//service", "service")
load("//verify.star", "at_ldap", "logs_in", "ready")

REQUIRES = requires(sidera = "[0.13.0,)")

TOOLS = tools(optional = ["ldappasswd", "mktemp"])

PARAMS = params(
    domain = param.string(default = "example.org"),
    down = param.string(doc = "the host that goes down"),
    alice_password = param.secret(doc = "her password"),
    new_password = param.secret(doc = "the one she takes for a while"),
)

def main(ctx):
    p = ctx.params
    hosts = [h for h in ctx.fleet.select("group:identity")]
    first = [h for h in hosts if h.name == p.down][0]
    left = [h for h in hosts if h.name != p.down]
    # the rc.d of a BSD takes no - in a name
    ldap = "iam_openldap" if p.down in ["freebsd", "openbsd"] else "iam-openldap"
    for name in ["keycloak", ldap]:
        service.service(first, name = name, state = "stopped", _become = True)
    change(left[0], p, p.alice_password, p.new_password)
    known(left, p, p.new_password, p.alice_password)
    for name in [ldap, "keycloak"]:
        service.service(first, name = name, state = "started", _become = True)
    retry(lambda: ready(first), attempts = 90, delay = "2s")
    known(hosts, p, p.new_password, p.alice_password)
    change(first, p, p.new_password, p.alice_password)
    known(hosts, p, p.alice_password, p.new_password)
    return {"without": first.name, "logged in on": [h.name for h in hosts]}

def change(h, p, old, new):
    cmd.sh(h, src = "passwd.sh", args = at_ldap(h, p), secret_env = {"OLD": old, "NEW": new}, _become = True)

def known(hosts, p, password, other):
    """Every host takes password, and not the other one."""
    for i, h in enumerate(hosts):
        retry(lambda: logs_in(h, hosts[i - 1], password), attempts = 15, delay = "2s")
    for h in hosts:
        if logs_in(h, h, other, ok = False) == "in":
            fail("%s: alice logs in with a password that is not hers" % h.name)
