"""Gives the lab's OpenBSD the X11 file sets of its release, which its image
leaves out and Java needs."""

load("@op//cmd", "cmd")

REQUIRES = requires(sidera = "[0.13.0,)")

TOOLS = tools(optional = ["ftp", "ldconfig", "mktemp", "signify", "tar", "tr", "uname"])

def main(ctx):
    cmd.ensure(ctx.fleet.host("openbsd"), src = "x11.sh", _become = True, _timeout = "10m")
