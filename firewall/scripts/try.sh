# try.sh: the rules of /etc/sidera-firewall.next, for a minute. Then the host goes back
# by itself to those of /etc/sidera-firewall.nft, or to none if it has none, unless
# load.sh makes them stay. The host does it, as sidera may be locked out by then.

# one of a run that was cut off
systemctl stop sidera-firewall-undo.timer 2>/dev/null || true
# what it goes back to is looked at then, not now: load.sh may have moved it on
systemd-run --quiet --collect --unit=sidera-firewall-undo --on-active=60 --timer-property=AccuracySec=1s \
	/bin/sh -c 'if [ -f /etc/sidera-firewall.nft ]; then exec nft -f /etc/sidera-firewall.nft; fi; nft delete table inet sidera'
nft -f /etc/sidera-firewall.next
