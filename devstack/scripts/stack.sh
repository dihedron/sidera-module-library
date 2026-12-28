# Has devstack-stack.service make the cloud, and waits for it. The unit goes on when
# the connection is lost: a run that comes later waits for the same one.
mark=/opt/stack/.sidera-stacked log=/opt/stack/logs/stack.sh.log

check() { [ -e "$mark" ]; }

running() { [ "$(systemctl show -p ActiveState --value devstack-stack)" = activating ]; }

apply() {
	running || systemctl start --no-block devstack-stack
	sleep 2
	while running; do sleep 5; done
	[ ! -e "$mark" ] || return 0
	echo "stack.sh failed; the end of $log:" >&2
	tail -n 30 "$log" >&2 || :
	return 1
}
