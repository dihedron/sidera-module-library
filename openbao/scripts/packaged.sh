# The program of an OpenBao that a package installed; nothing without one.
for f in /usr/bin/bao /usr/pkg/bin/bao; do
	[ ! -e "$f" ] || echo "$f"
done
# FreeBSD's and OpenBSD's packages use this module's own path
if [ -e /usr/local/bin/bao ]; then
	case $(uname -s) in
	FreeBSD) ! pkg -N >/dev/null 2>&1 || ! pkg which -q /usr/local/bin/bao >/dev/null 2>&1 || echo /usr/local/bin/bao ;;
	OpenBSD) ! pkg_info -E /usr/local/bin/bao >/dev/null 2>&1 || echo /usr/local/bin/bao ;;
	esac
fi
