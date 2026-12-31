# attests.sh: fails unless the sidera of a worker can answer the SPIRE agent
[ -x /usr/bin/sidera ] || { echo "there is no /usr/bin/sidera: install its package" >&2; exit 1; }
case "$(/usr/bin/sidera serve --help 2>&1)" in
*--attest*) ;;
*) echo "this sidera cannot tell SPIRE about runs: it needs 0.30.0" >&2; exit 1 ;;
esac
