"""What the sections share: files owned by root, and settings files.

The hosts that these functions get are those of h.as_user("root").
"""

load("@op//file", "file")

def put(h, path, data, mode = "0644", validate = None):
    r"""Writes a file of root, if it differs.

    Args:
      h (host): the host, as root.
      path (string): the file.
      data (string): its text.
      mode (string): its mode, in octal.
      validate (list[string]): a command that must accept the new file before it takes
        the place of the old one; "{}" stands for its path.

    Returns:
      bool: whether it changed.

    Fails:
      When validate refuses the file, which stays as it was then.

    Example:
      put(h, "/etc/sudoers.d/ops", "%ops ALL=(ALL) ALL\n", mode = "0440", validate = ["visudo", "-cqf", "{}"])
    """
    return file.content(h, path = path, data = data, mode = mode, validate = validate, owner = "root", group = "root").changed

def directory(h, path, mode = "0755"):
    """Makes a directory of root, if it is missing.

    Args:
      h (host): the host, as root.
      path (string): the directory; the one above it must be there.
      mode (string): its mode, in octal.

    Returns:
      bool: whether it changed.

    Example:
      directory(h, "/etc/systemd/journald.conf.d")
    """
    return file.directory(h, path = path, mode = mode, owner = "root", group = "root").changed

def conf(title, lines):
    """Makes the text of a settings file, with the heading that all of them have.

    Args:
      title (string): what the settings are about, for the heading.
      lines (list[string]): the settings.

    Returns:
      string: the text.

    Example:
      put(h, "/etc/security/limits.d/cis.conf", conf("no core dumps", ["* hard core 0"]))
    """
    return "\n".join(["# CIS Rocky Linux 10: " + title + ". Managed by sidera."] + lines) + "\n"

def settings(values, sep = " "):
    """Makes a line of each setting.

    Args:
      values (map[string, any]): the settings: what goes after each name.
      sep (string): what stands between the two.

    Returns:
      list[string]: the lines, for conf().

    Example:
      settings({"MaxAuthTries": 4, "UsePAM": "yes"})   # ["MaxAuthTries 4", "UsePAM yes"]
    """
    return ["%s%s%s" % (k, sep, v) for k, v in values.items()]
