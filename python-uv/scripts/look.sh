# look.sh [PATH]: the version of uv or "none", the architecture, "ours" if the module put
# uv in /usr/local/bin or "other", and with a PATH "root" if only root can make it or "ok";
# and "tar" if that is missing
have=
! sr_have uv || have=$(uv --version 2>/dev/null | awk '{ print $2; exit }') || have=
case $(sr_readlink /usr/local/bin/uv 2>/dev/null || true) in
/opt/uv/*) whose=ours ;;
*) whose=other ;;
esac
how=ok
if [ $# -gt 0 ]; then
	above=${1%/*}
	[ -e "$1" ] || [ -w "${above:-/}" ] || how=root
fi
if sr_have tar; then missing=; else missing=' tar'; fi
printf '%s %s %s %s%s\n' "${have:-none}" "$(uname -m)" "$whose" "$how" "$missing"
