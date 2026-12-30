# look.sh PATH: "root" if only root can make the directory, or "ok"; and "missing" if
# the host cannot make environments of Python
[ "$(id -u)" != 0 ] || sr_fail "pip does not run as root: name the account that the environment belongs to" precondition
above=${1%/*}
if [ -e "$1" ] || [ -w "${above:-/}" ]; then how=ok; else how=root; fi
if python3 -I -c 'import ensurepip, venv' 2>/dev/null; then missing=; else missing=' missing'; fi
printf '%s%s\n' "$how" "$missing"
