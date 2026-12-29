# cron.sh NAME USER: the job in the crontab of USER, as the line $LINE under a
# comment that names it, and in that of nobody else; in none without USER

mark="# sidera-job-$1"

# tabs: the directory of the crontabs, which is not the same everywhere
tabs() {
	for dir in /var/spool/cron/crontabs /var/cron/tabs /var/spool/cron; do
		if [ -d "$dir" ]; then
			echo "$dir"
			return
		fi
	done
}

# owners: who has the job, a line each
owners() {
	dir=$(tabs)
	[ -n "$dir" ] || return 0
	for file in "$dir"/*; do
		if [ -f "$file" ] && grep -qxF -e "$mark" "$file"; then echo "${file##*/}"; fi
	done
}

# runs: whether a cron daemon does, or no job ever starts
runs() {
	if [ -r /proc/self/comm ]; then
		cat /proc/[0-9]*/comm 2>/dev/null | grep -qx -e cron -e crond
	else
		pgrep -x cron >/dev/null
	fi
}

check() {
	[ "$(owners)" = "$2" ] || return 1
	[ -n "$2" ] || return 0
	[ "$(awk -v mark="$mark" 'found { print; exit } $0 == mark { found = 1 }' "$(tabs)/$2")" = "$LINE" ] && runs
}

# without OWNER: the crontab without the job. It is read in full first: what
# failed to be read must not take its place.
without() {
	old=$(crontab -u "$1" -l)
	printf '%s\n' "$old" | awk -v mark="$mark" '$0 == mark { skip = 2 } skip > 0 { skip--; next } { print }'
}

apply() {
	if [ -n "$2" ]; then
		sr_have crontab || sr_missing crontab
		runs || sr_fail "no cron daemon runs on this host, so the job would never start" precondition
		id -u "$2" >/dev/null 2>&1 || sr_fail "there is no user $2" precondition
	fi
	for owner in $(owners); do
		[ "$owner" != "$2" ] || continue
		rest=$(without "$owner")
		if [ -n "$rest" ]; then
			printf '%s\n' "$rest" | crontab -u "$owner" -
		else
			crontab -u "$owner" -r
		fi
	done
	[ -n "$2" ] || return 0
	rest=
	[ ! -f "$(tabs)/$2" ] || rest=$(without "$2")
	{
		[ -z "$rest" ] || printf '%s\n' "$rest"
		printf '%s\n' "$mark" "$LINE"
	} | crontab -u "$2" -
}
