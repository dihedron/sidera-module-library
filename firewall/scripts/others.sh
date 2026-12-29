# What else on this host decides about what comes in, a line each: firewalld, ufw,
# or "table FAMILY NAME" for a table of nftables that drops unless told otherwise;
# and "container NAME PORTS" for each that publishes ports to other machines.
{
	if sr_have docker; then docker ps --format '{{.Names}} {{.Ports}}' 2>/dev/null || true; fi
	if sr_have podman; then podman ps --format '{{.Names}} {{.Ports}}' 2>/dev/null || true; fi
} | awk '{
	name = $1
	$1 = ""
	n = split($0, ports, ",")
	open = ""
	for (i = 1; i <= n; i++) {
		gsub(/ /, "", ports[i])
		if (ports[i] ~ /->/ && ports[i] !~ /^(127\.|\[::1\]:|::1:)/) open = open " " ports[i]
	}
	# docker may be another name of podman
	if (open != "" && !seen[name]++) print "container " name open
}'
# systemd first: firewall-cmd may wait ten seconds for a firewalld that is off
if systemctl is-active firewalld.service >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then echo firewalld; fi
ufw=no
if sr_have ufw && ufw status | grep -qx "Status: active"; then
	echo ufw
	ufw=yes
fi
sr_have nft || exit 0
tables=$(nft list ruleset 2>/dev/null)
printf '%s\n' "$tables" | awk -v ufw="$ufw" '
	$1 == "table" { table = $2 " " $3 }
	/type filter hook input .*policy drop/ {
		if (table == "inet sidera" || ufw == "yes" && table ~ /^ip6? filter$/) next
		if (!seen[table]++) print "table " table
	}'
