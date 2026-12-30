# reasons.sh: why this host should restart, a line each

# flavour: of the names of kernels, what is not a version: "-generic", "-lts",
# "-cloud-amd64", "+rt"; empty for the usual one of Enterprise Linux
flavour() { sed -e 's/^.*\.\(x86_64\|aarch64\|ppc64le\|s390x\)//' -e 's/^[0-9][^-]*\(-[0-9][^-]*\)*//'; }

contained=no
if sr_have systemd-detect-virt; then
	! systemd-detect-virt -cq || contained=yes
elif [ -e /.dockerenv ] || tr '\0' '\n' </proc/1/environ 2>/dev/null | grep -q '^container='; then
	contained=yes
fi

runs=$(uname -r)
if [ "$contained" = no ] && [ -d /lib/modules ]; then
	kind=$(printf '%s\n' "$runs" | flavour)
	newest=$(for dir in /lib/modules/*/kernel; do
		[ -d "$dir" ] || continue
		dir=${dir%/kernel}
		name=${dir##*/}
		[ "$(printf '%s\n' "$name" | flavour)" != "$kind" ] || printf '%s\n' "$name"
	done | sort -V | tail -n 1)
	if [ -n "$newest" ] && [ "$newest" != "$runs" ]; then
		echo "the kernel $newest is installed, and $runs runs"
	fi
fi

# since: when the host started, in seconds since 1970
since=$(awk -v ticks="$(getconf CLK_TCK 2>/dev/null || echo 100)" '
	FNR == NR { if ($1 == "btime") boot = $2; next }
	{ sub(/^.*\) /, ""); print int(boot + $20 / ticks) }' /proc/stat /proc/1/stat)

# newer: of lines "SECONDS NAME", those of packages that only a restart renews, if
# they were installed after the start
newer() {
	awk -v since="$since" '
		$1 > since && $2 ~ /^(libc6|glibc|systemd|dbus|dbus-broker|dbus-daemon|linux-firmware|firmware-[a-z0-9-]+|intel-microcode|amd64-microcode|microcode_ctl)$/ {
			if (!seen[$2]++) print $2 " was updated after the start of the host"
		}'
}
if sr_have dpkg-query; then
	for list in /var/lib/dpkg/info/*.list; do
		name=${list##*/}
		name=${name%.list}
		case $name in
		libc6* | systemd* | dbus* | linux-firmware* | firmware-* | *-microcode*) echo "$(stat -c %Y "$list") ${name%%:*}" ;;
		esac
	done | newer
elif sr_have rpm; then
	rpm -qa --qf '%{INSTALLTIME} %{NAME}\n' | newer
elif grep -q ' (deleted)$' /proc/1/maps 2>/dev/null; then
	# apk does not say when a package came
	echo "the first process still runs with files that an update replaced"
fi

if [ -e /run/reboot-required ]; then
	echo "/run/reboot-required says so"
fi
