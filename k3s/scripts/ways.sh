# ways.sh ADDRESS:PORT...: as ways.bash.sh, for Alpine, with the wget of BusyBox
for t; do
	(
		case $(wget -T 5 -O /dev/null "http://$t/" 2>&1) in
		*"timed out"* | *unreachable* | *prohibited*) ;;
		*) echo "$t" ;;
		esac
	) &
done
wait
