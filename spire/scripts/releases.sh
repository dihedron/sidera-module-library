# releases.sh: the directories of the releases of SPIRE, one to a line
for d in /opt/spire-[0-9]*; do
	[ ! -d "$d" ] || echo "$d"
done
