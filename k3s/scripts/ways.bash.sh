# ways.bash.sh ADDRESS:PORT...: prints the ports that this host gets through to, all tried
# at once. bash runs it, as other shells cannot connect. A port that nobody listens on
# answers "refused": the way there is free. A firewall says nothing, or something else.
LC_ALL=C
{
	pids=
	for t; do
		# one process each, and no $(...) in it: a child of its own would outlive the kill
		# shellcheck disable=SC3025
		(: <"/dev/tcp/${t%:*}/${t##*:}" && echo "open $t") 2>&1 &
		pids="$pids $!"
	done
	# a connection that nobody answers would go on for two minutes
	sleep 5
	for p in $pids; do
		kill "$p" 2>/dev/null || true
	done
} | sed -n -e 's/^open //p' -e 's|.*/dev/tcp/\([^/]*\)/\([0-9]*\): Connection refused.*|\1:\2|p'
