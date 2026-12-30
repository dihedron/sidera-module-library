"""Who may run what as another user, with sudo or doas.

A rule is a file of its own, for sudo or, on Alpine, for doas. It allows what it says
and no more: it refuses a command that somebody else than root can change, and a
change after which sidera itself could no longer become root.

  rule(h, name = "deploy", users = ["deploy"], commands = ["/usr/bin/systemctl restart shop"], password = False)
  no_rule(h, name = "deploy")
"""

load("@op//cmd", "cmd")

REQUIRES = requires(sidera = "[0.18.0,)")

TOOLS = tools(
    # visudo comes with sudo
    optional = ["cp", "grep", "sleep", "visudo"],
)

def _account(what, name):
    """Refuses what is not the name of an account; capitals are an alias of sudo."""
    if not re.match(r"[A-Za-z_][A-Za-z0-9_.-]{0,31}$", name) or name == name.upper():
        fail("%s: %r is not the name of an account" % (what, name))

def _words(command, wildcards):
    """The words of a command, once it says one thing only to sudo and to doas."""
    words = command.split(" ")
    if not re.match(r"/[A-Za-z0-9_@%+.:=,/-]*[A-Za-z0-9_@%+.:=,-]$", words[0]) or [p for p in words[0].split("/")[1:] if p in ["", ".", ".."]]:
        fail("commands: %r must begin with the full path of a program" % command)
    for w in words[1:]:
        if w == "":
            fail("commands: %r: one blank goes between two words, and none at the end" % command)
        if "*" in w and not wildcards:
            fail("commands: %r: a * fits blanks and slashes too, and so any more arguments: list what is allowed, or set wildcards" % command)
        if not re.match(r"[A-Za-z0-9_@%+.:=,/*-]+$", w):
            fail("commands: %r: the argument %r may have letters, digits and _ @ %% + . : = , / - only: for others, put a script of root on the host and allow that" % (command, w))
    return words

def _sudo(who, words, as_user, tags):
    """The line of sudo."""
    def command(w):
        if w == ["ALL"]:
            return "ALL"
        if w[1:] == ["*"]:
            return _escaped(w[0]) # alone, it may have any arguments
        return " ".join([_escaped(x) for x in w]) if len(w) > 1 else _escaped(w[0]) + ' ""'

    return "%s ALL=(%s) %s %s" % (", ".join(who), as_user, " ".join(tags), ", ".join([command(w) for w in words]))

def _escaped(word):
    """A word without the meaning that sudo gives to some characters."""
    return word.replace(",", "\\,").replace(":", "\\:").replace("=", "\\=")

def _doas(who, words, as_user, password, setenv):
    """The lines of doas, which has one for each account and command."""
    lines = []
    for w in words:
        command = ""
        if w != ["ALL"]:
            command = " cmd " + w[0]
            if w[1:] != ["*"]:
                command += " args" + "".join([' "%s"' % x for x in w[1:]]) # or "as" would be a word of doas
        for name in who:
            lines.append("permit%s%s %s%s%s" % (
                "" if password else " nopass",
                " keepenv" if setenv else "",
                name,
                "" if as_user == "ALL" else " as " + as_user,
                command,
            ))
    return "\n".join(lines)

def _look(h, want, name, commands = []):
    """What the host has for rules, and the files that this one has already.

    None in a simulation, if something is missing that a step before may bring.
    """
    if not re.match(r"[A-Za-z0-9][A-Za-z0-9_-]{0,63}$", name):
        fail("name %r: it must be letters, digits, _ and -, at most 64" % name)
    said = cmd.query(h, src = "sudo/scripts/look.sh", args = [want, name] + commands, _become = True).out.stdout
    if not is_known(said):
        return None, []
    lines = said.splitlines()
    return (
        "sudo" if "sudo" in lines else "doas",
        [l.removeprefix("old ") for l in lines if l.startswith("old ")],
    )

def _file(h, path, text):
    """Puts a rule into its file, or removes the file, if sidera can become root afterwards."""
    changed = False
    for step in ["try", "keep"]:
        done = attempt(cmd.ensure, h, src = "sudo/scripts/rule.sh", args = [step, path], env = {"TEXT": text}, _become = True)
        if done.error and done.error.kind == "become_failed":
            fail("%s: sidera can no longer become root, so the host undoes the change within a minute. The last rule that fits counts: does this one ask the account of sidera for a password? %s" % (h.name, done.error.message))
        if done.error:
            fail("%s: %s" % (h.name, done.error.message))
        changed = done.value.changed or changed
    return changed

def rule(h, name, commands, users = [], groups = [], as_user = "root", password = True, setenv = False, noexec = False, wildcards = False):
    """Makes sure that some accounts may run some commands as another user.

    The rule is /etc/sudoers.d/sidera-NAME, or /etc/doas.d/sidera-NAME.conf where doas
    is installed and sudo is not. The change stays only if sidera can
    become root afterwards, or else the host undoes it within a minute. If several
    rules fit a command, the last one counts, by the names of the files.

    A command is allowed with the arguments that it has here, and with no others. Many
    programs can start a shell, such as vi, less, find and tar: whoever may run one as
    root is root.

    Args:
      h (host): the host.
      name (string): the name of the rule: letters, digits, _ and -.
      commands (list[string]): the commands, each with the full path of the program and
        its arguments, with one blank between them. ["ALL"] allows everything.
      users (list[string]): the accounts that may.
      groups (list[string]): the groups whose members may.
      as_user (string): the account that the commands run as; "ALL" for any.
      password (bool): ask for the account's own password.
      setenv (bool): let the account set variables of the environment for the command,
        which can make most programs do something else.
      noexec (bool): keep the command from starting others. It does not hold for a
        program that is linked statically. With sudo only.
      wildcards (bool): allow a * in arguments. It fits anything, blanks and slashes
        too. Alone after the program, as in "/usr/bin/id *", it allows any arguments,
        and none. sudo-rs and doas take it only there, and sudo-rs also at the end.

    Returns:
      bool: whether something changed.

    Fails:
      When nobody is named, or a command is not a full path or has a character that
      sudo or doas could read in its own way. With precondition when somebody else than
      root can change a command or a directory above it, or when the host has neither
      sudo nor doas. When the host refuses the rule, or its rules have a mistake
      already. When sidera could no longer become root, which undoes the change.

    Example:
      rule(h, name = "deploy", users = ["deploy"], commands = ["/usr/bin/systemctl restart shop"], password = False)
      rule(h, name = "ops", groups = ["ops"], commands = ["ALL"], as_user = "ALL")
    """
    for u in users:
        _account("users", u)
    for g in groups:
        _account("groups", g)
    if not users and not groups:
        fail("%s: users or groups must say who may" % name)
    if as_user != "ALL":
        _account("as_user", as_user)
    if not commands:
        fail("%s: commands is empty: no_rule() removes a rule" % name)
    if "ALL" in commands:
        if len(commands) > 1:
            fail("%s: ALL has all other commands in it" % name)
        words = [["ALL"]]
    else:
        words = [_words(c, wildcards) for c in commands]
    if wildcards:
        log.warn("%s: the rule %s may have a *, which fits any arguments" % (h.name, name))

    tool, old = _look(h, "rule", name, [w[0] for w in words if w != ["ALL"]])
    if not tool:
        return True
    if tool == "sudo":
        path = "/etc/sudoers.d/sidera-" + name
        text = _sudo(users + ["%" + g for g in groups], words, as_user, [
            "PASSWD:" if password else "NOPASSWD:",
            "SETENV:" if setenv else "NOSETENV:",
        ] + (["NOEXEC:"] if noexec else []))
    else:
        if noexec:
            fail("%s has doas, which has no noexec" % h.name)
        if [w for w in words if [x for x in w[1:] if "*" in x] and w[1:] != ["*"]]:
            fail("%s has doas, for which a * is only a star: use it alone after the program" % h.name)
        path = "/etc/doas.d/sidera-%s.conf" % name
        text = _doas(users + [":" + g for g in groups], words, as_user, password, setenv)
    changed = _file(h, path, "# sidera: sudo/sudo.star\n" + text)
    for other in old:
        if other != path: # sudo came after doas, or went
            changed = _file(h, other, "") or changed
    return changed

def no_rule(h, name):
    """Makes sure that a host does not have a rule of rule().

    Args:
      h (host): the host.
      name (string): the name that rule() got.

    Returns:
      bool: whether something changed.

    Fails:
      When the name cannot be one, or when sidera could no longer become root, which
      undoes the change.

    Example:
      no_rule(h, name = "deploy")
    """
    _, old = _look(h, "none", name)
    return any([_file(h, path, "") for path in old])
