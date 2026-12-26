"""Prepares the lab's machines of the group selinux: SELinux enforcing, as
their installers leave it. The images come without it; the first start gives
every file a label, and only then can the policy be enforced."""

load("@op//cmd", "cmd")
load("@op//file", "file")
load("@op//pkg", "pkg")
load("@op//system", "system")

REQUIRES = requires(sidera = "[0.13.0,)")

TOOLS = tools(
    optional = ["getenforce", "setenforce"],
    provides = provides(packages = ["selinux-policy-targeted"]),
)

def main(ctx):
    parallel(ctx.fleet.select("group:selinux"), selinux)

def selinux(h):
    path = "/etc/systemd/system/lxd-agent.service.d"
    file.directory(h, path = path, _become = True)
    file.copy(h, src = "files/lxd-agent.conf", dest = path + "/selinux.conf", _become = True)
    pkg.package(h, name = "selinux-policy-targeted", _become = True)

    def mode(name):
        file.line(h, path = "/etc/selinux/config", line = "SELINUX=" + name, match = "^SELINUX=", _become = True)

    # left by the package, and removed once the labels are there
    if file.stat(h, path = "/.autorelabel", _become = True).out.exists:
        mode("permissive")
        system.reboot(h, _become = True)
    mode("enforcing")
    cmd.ensure(h, check = '[ "$(getenforce)" = Enforcing ]', script = "setenforce 1", _become = True)
