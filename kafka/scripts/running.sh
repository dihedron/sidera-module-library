# running.sh: the release of the Kafka that runs, from the names of its
# libraries in its command line; nothing if none runs. It may not be the one
# that /opt/kafka points to by now.
if [ -r /proc/self/cmdline ]; then
	for f in /proc/[0-9]*/cmdline; do
		# a process may end meanwhile
		tr '\0' '\n' <"$f" 2>/dev/null && echo || true
	done
else
	ps -axww -o args
fi | sed -n '/kafka_[0-9.]*-[0-9.]*\.jar/{s/.*kafka_[0-9.]*-\([0-9.]*\)\.jar.*/\1/p;q;}'
