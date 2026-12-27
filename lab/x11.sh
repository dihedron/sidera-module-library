# check: the X11 libraries are there. apply: unpack the file sets that hold
# them, signed by OpenBSD, for this release.
check() {
	[ -e /usr/X11R6/lib/libX11.a ]
}

apply() {
	r="$(uname -r)"
	v="$(printf %s "$r" | tr -d .)"
	dir="$(mktemp -d /home/x11.XXXXXXXX)"
	trap 'rm -rf "$dir"' EXIT
	cd "$dir"
	for f in SHA256.sig "xbase$v.tgz" "xfont$v.tgz" "xserv$v.tgz" "xshare$v.tgz"; do
		ftp -V -o "$f" "https://cdn.openbsd.org/pub/OpenBSD/$r/$(uname -m)/$f"
	done
	signify -Cp "/etc/signify/openbsd-$v-base.pub" -x SHA256.sig "xbase$v.tgz" "xfont$v.tgz" "xserv$v.tgz" "xshare$v.tgz"
	for f in x*.tgz; do
		tar -C / -xzphf "$f"
	done
	ldconfig -m /usr/X11R6/lib
}
