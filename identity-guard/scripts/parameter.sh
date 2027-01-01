# parameter.sh: has the boot loader start the kernel with bpf among the security
# modules, beside those that are active now. It counts from the next start.
GRUB=/etc/default/grub.d/99-identity-guard.cfg

check() {
	if sr_have grubby; then
		grubby --info=DEFAULT | grep -q 'lsm=[^" ]*bpf'
	else
		grep -q 'lsm=[^" ]*bpf' /boot/grub/grub.cfg
	fi
}

apply() {
	parameter="lsm=$(cat /sys/kernel/security/lsm),bpf"
	if sr_have grubby; then
		grubby --update-kernel=ALL --args="$parameter"
	elif sr_have update-grub; then
		mkdir -p "${GRUB%/*}"
		echo "GRUB_CMDLINE_LINUX=\"\$GRUB_CMDLINE_LINUX $parameter\"" >"$GRUB"
		update-grub 2>&1
	else
		sr_fail "this host starts neither with GRUB nor with grubby: add $parameter to the parameters of its kernel" missing_tool
	fi
}
