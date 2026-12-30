# clock.sh: what sets the clock of this host, a word for each: "container", "chrony",
# "timesyncd" where they are installed, "chrony-runs", "timesyncd-runs", and "ntpd-runs"
# for any other
if ! grep -q '^ *0 *0 *4294967295$' /proc/self/uid_map; then
	echo container
else
	# CAP_SYS_TIME is bit 25 of what a process may ever have
	bits=$(sed -n 's/^CapBnd:[[:space:]]*//p' /proc/self/status)
	tail=${bits#"${bits%???????}"}
	case $tail in [2367abefABEF]*) ;; *) echo container ;; esac
fi
if sr_have chronyd; then echo chrony; fi
if [ -d /run/systemd/system ] && systemctl cat systemd-timesyncd.service >/dev/null 2>&1; then echo timesyncd; fi
for comm in /proc/[0-9]*/comm; do cat "$comm" 2>/dev/null || true; done | sort -u | while read -r name; do
	case $name in
	chronyd) echo chrony-runs ;;
	systemd-timesyn) echo timesyncd-runs ;;
	ntpd | openntpd | ntpd-rs | ntp-daemon) echo ntpd-runs ;;
	esac
done
