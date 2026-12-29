# What else on this host decides about what comes in, a line each: firewalld, ufw,
# or "table FAMILY NAME" for a table of nftables that drops unless told otherwise.
if sr_have firewall-cmd && firewall-cmd --state >/dev/null 2>&1; then echo firewalld; fi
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
