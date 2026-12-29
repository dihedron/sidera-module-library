# entry.sh: has the SPIRE Server keep an entry. SOCKET create|update ARGUMENT...
socket=$1 verb=$2
shift 2
exec /usr/local/bin/spire-server entry "$verb" -socketPath "$socket" "$@"
