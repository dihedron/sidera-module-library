# api.sh: runs a command of a program of SPIRE through its socket, for commands
# that only look. PROGRAM SOCKET COMMAND...
program=$1 socket=$2
shift 2
case $program in
spire-server) exec /usr/local/bin/spire-server "$@" -socketPath "$socket" ;;
spire-agent) exec /usr/local/bin/spire-agent "$@" -socketPath "$socket" ;;
esac
echo "no program $program" >&2
exit 2
