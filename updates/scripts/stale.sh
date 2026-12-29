# stale.sh: the services with a process that still runs a program, or a library, that
# was deleted or replaced, a line each
for maps in /proc/[0-9]*/maps; do
	grep -q '[[:xdigit:]] r-xp .* /\(usr\|lib\|lib64\|bin\|sbin\|opt\)/.* (deleted)$' "$maps" 2>/dev/null || continue
	# "0::/system.slice/nginx.service", or "0::/openrc.nginx"
	sed -n -e 's/^[^:]*:[^:]*:.*\/\([^/]*\)\.service.*$/\1/p' -e 's/^[^:]*:[^:]*:.*\/openrc[./]\([^/]*\).*$/\1/p' "${maps%maps}cgroup" 2>/dev/null | sed 1q
done | sort -u
