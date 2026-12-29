# timer.sh present|absent NAME: the timer of a job, whose files are there
# already, or no timer and no files

unit=sidera-job-$2
at=/etc/systemd/system/$unit

check() {
	if [ "$1" = absent ]; then
		[ ! -e "$at.timer" ] && [ ! -e "$at.service" ]
		return
	fi
	[ -f "$at.timer" ] && [ -f "$at.service" ] || return 1
	# systemd says so when a file is newer than what it has read
	[ "$(systemctl show -p NeedDaemonReload "$unit.timer")" = NeedDaemonReload=no ] || return 1
	[ "$(systemctl show -p NeedDaemonReload "$unit.service")" = NeedDaemonReload=no ] || return 1
	systemctl is-enabled "$unit.timer" >/dev/null 2>&1 && systemctl is-active "$unit.timer" >/dev/null
}

# apply: a job that runs at the moment goes on to its end
apply() {
	if [ "$1" = present ]; then
		systemctl daemon-reload
		systemctl enable "$unit.timer"
		systemctl restart "$unit.timer"
		return
	fi
	[ ! -e "$at.timer" ] || systemctl disable --now "$unit.timer"
	rm -f -- "$at.timer" "$at.service" "/var/lib/systemd/timers/stamp-$unit.timer"
	systemctl daemon-reload
}
