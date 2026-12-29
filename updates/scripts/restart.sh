# restart.sh SERVICE...: restarts each; one that fails does not stop the others
failed=
for name; do
	if [ -d /run/systemd/system ]; then
		systemctl restart "$name.service" || failed="$failed $name"
	else
		rc-service "$name" restart >&2 || failed="$failed $name"
	fi
done
[ -z "$failed" ] || sr_fail "these services did not start again:$failed"
