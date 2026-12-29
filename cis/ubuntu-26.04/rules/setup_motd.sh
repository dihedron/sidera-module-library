# After the login, PAM shows /etc/motd and nothing else: not the message that
# Ubuntu makes, which tells its version.

check() {
	if grep -hE '^[^#]*pam_motd\.so' /etc/pam.d/* | grep -qv 'motd=/etc/motd'; then exit 1; fi
}

apply() {
	grep -lE '^[^#]*pam_motd\.so' /etc/pam.d/* | while IFS= read -r f; do
		sed -i -E -e '/^[^#]*pam_motd\.so[[:space:]]+noupdate/d' \
			-e '/^[^#]*pam_motd\.so/s#motd=[^[:space:]]+#motd=/etc/motd#' "$f"
	done
}
