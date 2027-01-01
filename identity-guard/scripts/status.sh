# status.sh: the version, whether the service runs, and what the kernel has in force,
# as lines of their own; the last part has as many as it needs
if ! sr_have identity-guard; then exit 0; fi
if sr_have dpkg-query && dpkg-query -W identity-guard >/dev/null 2>&1; then
	dpkg-query -W -f '${Version}\n' identity-guard
else
	rpm -q --qf '%{VERSION}-%{RELEASE}\n' identity-guard
fi
systemctl is-active identity-guard || true
identity-guard policy show 2>&1 || true
