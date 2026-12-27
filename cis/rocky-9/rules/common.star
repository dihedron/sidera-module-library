"""What the sections share: files owned by root, and drop-in settings."""

load("@op//file", "file")

def put(h, path, data, mode = "0644", validate = None):
    """Writes a file of root, which the command validate accepts first; true if it changed."""
    return file.content(h, path = path, data = data, mode = mode, validate = validate, owner = "root", group = "root").changed

def directory(h, path, mode = "0755"):
    return file.directory(h, path = path, mode = mode, owner = "root", group = "root").changed

def conf(title, lines):
    """The text of a settings file, with the heading all of them have."""
    return "\n".join(["# CIS Rocky Linux 9: " + title + ". Managed by sidera."] + lines) + "\n"

def settings(values, sep = " "):
    return ["%s%s%s" % (k, sep, v) for k, v in values.items()]
