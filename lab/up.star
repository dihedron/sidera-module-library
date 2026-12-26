"""Builds the library's lab, or completes a partial one, and starts it: the
LXD objects, the machines with cloud-init, and .state/fleet.star, with the
host keys read through LXD's agent, so that SSH accepts only those."""

load("@op//local", "local")
load("@op//lxd", "lxd")
load("//machines.star", "OWNER", "chosen", "lab_params")

REQUIRES = requires(sidera = "[0.13.0,)", plugins = {"lxd": "[0.6.0,)"})

PARAMS = lab_params()

FLEET = """# The library's lab, written by lab/up.star: do not edit.
defaults = dict(user = "deploy", become = "sudo")
{{range .groups}}
group("{{.}}")
{{- end}}
{{range .hosts}}
host("{{.name}}", address = "{{.address}}", groups = {{.groups}},
     host_key = "{{.key}}", **defaults)
{{- end}}
"""

def main(ctx):
    p = ctx.params
    lx = lxd.connect(owner = OWNER)
    lxd.storage_pool(lx, name = p.pool, driver = p.pool_driver, source = p.storage)
    lxd.network(lx, name = p.network, config = {
        "ipv4.address": p.subnet + ".1/24",
        "ipv4.nat": "true",
        "ipv6.address": "none",
        "dns.domain": "modules.lab",
    })
    lxd.project(lx, name = p.project, features = {"images": False, "profiles": True})

    lp = lxd.connect(project = p.project, owner = OWNER)
    key = local.read(src = ".state/id_ed25519.pub").out.content.strip()
    cloud = template.render(local.read(src = "user-data.yaml").out.content, key = key)
    machines = chosen(p.only)
    listening = local.read(src = "listening.sh").out.content
    # two at a time: LXD gives up on an image whose volume a busy disk holds for 5 minutes
    hosts = []
    for i in range(0, len(machines), 2):
        hosts += join([spawn(machine, lp, p, m, cloud, listening) for m in machines[i:i + 2]])
    if None in hosts:
        return None  # simulate: no machine to ask yet
    # its own file: the host keys change when a machine is made again
    groups = sorted({g: True for m in machines for g in m["groups"]}.keys())
    local.write(dest = ".state/fleet.star", content = template.render(FLEET, hosts = hosts, groups = groups), mode = "0600", overwrite = True)
    return [h["name"] for h in hosts]

def machine(lx, p, m, cloud, listening):
    name = m["name"]
    vm = lxd.instance(lx, name = name, type = "virtual-machine", image = m["image"], state = "running", wait_agent = True,
                      _timeout = "30m", config = {
                          "limits.cpu": p.cpus,
                          "limits.memory": p.memory,
                          "security.secureboot": "false",
                          "cloud-init.user-data": cloud,
                      }, devices = {
                          "root": {"type": "disk", "path": "/", "pool": p.pool, "size": p.disk},
                          "eth0": {"type": "nic", "network": p.network, "name": "eth0", "ipv4.address": "%s.%d" % (p.subnet, m["host"])},
                      })
    if not is_known(vm.out.json):
        return None
    r = lxd.exec_query(lx, instance = name, argv = ["cloud-init", "status", "--wait"], _timeout = "20m").out
    if r.rc not in (0, 2):  # 2: done, with warnings
        fail("%s: cloud-init did not finish: lxc --project %s exec %s -- cat /var/log/cloud-init-output.log" % (name, p.project, name))
    up = lxd.exec_query(lx, instance = name, argv = ["sh", "-c", listening]).out
    if up.rc != 0:
        fail("%s: %s" % (name, up.stderr.strip()))
    keys = lxd.exec_query(lx, instance = name, argv = ["cat", "/etc/ssh/ssh_host_ed25519_key.pub"]).out
    if keys.rc != 0:
        fail("%s: no host key: %s" % (name, keys.stderr.strip()))
    return {
        "name": name,
        "address": "%s.%d" % (p.subnet, m["host"]),
        "groups": json.encode(m["groups"]),
        "key": keys.stdout.strip(),
    }
