# environment.sh DEST TEXT HASHES BUILD INDEX USER: DEST is a virtual environment of
# Python with the packages of TEXT, the lines of a file of requirements, and with what
# those need. It runs as the account that it belongs to. PASSWORD is the one of USER.
#
# DEST/.sidera holds the checksum of TEXT and what was installed then. If both still
# hold, the index is not asked.

# own ARGUMENT...: the Python of the environment, and never that of the system
own() {
	[ -x "$dest/bin/python" ] || return 1
	PATH="$dest/bin:$PATH" python -I "$@"
}

# state: what would be in DEST/.sidera now
state() {
	printf '%s\n' "$text" | sr_sha256 /dev/stdin
	own -m pip --disable-pip-version-check freeze --all
}

# starts: the environment is there, and is of the Python that the host has now
starts() {
	[ -f "$dest/pyvenv.cfg" ] &&
		have=$(own -c 'import sys, pip; print("%d.%d" % sys.version_info[:2])' 2>/dev/null) &&
		[ "$have" = "$(python3 -I -c 'import sys; print("%d.%d" % sys.version_info[:2])')" ]
}

prepare() {
	dest=$1 text=$2 hashes=$3 build=$4 index=$5 user=$6
	cd /
}

check() {
	prepare "$@"
	starts && [ -f "$dest/.sidera" ] && [ "$(cat "$dest/.sidera")" = "$(state)" ]
}

apply() {
	prepare "$@"
	if ! starts; then
		if [ -e "$dest" ] && [ ! -f "$dest/pyvenv.cfg" ] && [ -n "$(ls -A "$dest")" ]; then
			sr_fail "$dest is no environment of Python, and not empty" precondition
		fi
		python3 -I -m venv --clear "$dest" >&2
	fi
	work=$(sr_mktemp -d)
	trap 'rm -rf -- "${work:?}"' EXIT
	printf '%s\n' "$text" >"$work/requirements.txt"
	if [ -n "$index" ]; then
		if [ -n "$user" ]; then
			# in the environment only: other accounts see the arguments
			index="https://$(encoded "$user"):$(encoded "$PASSWORD")@${index#https://}"
		fi
		export PIP_INDEX_URL="$index"
		# pip has authorities of its own, and an own index often one that only the host knows
		for file in /etc/ssl/certs/ca-certificates.crt /etc/pki/tls/certs/ca-bundle.crt; do
			[ ! -f "$file" ] || export PIP_CERT="$file"
		done
	fi
	unset PASSWORD
	set -- install -q --no-input --no-cache-dir -r "$work/requirements.txt"
	[ "$hashes" != yes ] || set -- "$@" --require-hashes
	[ "$build" = yes ] || set -- "$@" --only-binary :all:
	own -m pip --disable-pip-version-check "$@" >&2 ||
		sr_fail "pip cannot install the packages${index:+ (it finds no versions also if the index refuses the user or the password)}" exit_code
	unset PIP_INDEX_URL
	surplus >"$work/surplus"
	if [ -s "$work/surplus" ]; then
		own -m pip --disable-pip-version-check uninstall -q -y -r "$work/surplus" >&2
	fi
	state >"$work/state"
	cat "$work/state" >"$dest/.sidera"
}

# encoded TEXT: as it is written in an address
encoded() { printf '%s' "$1" | od -An -v -tx1 | sed 's/[^0-9a-f]//g; s/../%&/g' | awk '{ printf "%s", $0 }'; }

# surplus: the packages that neither TEXT names nor one of its packages needs
surplus() {
	own - "$work/requirements.txt" <<-'END'
		import re, sys
		from importlib.metadata import distributions
		from pip._vendor.packaging.requirements import Requirement

		def plain(name):
		    return re.sub(r"[-_.]+", "-", name).lower()

		have = {plain(d.metadata["Name"]): d for d in distributions()}
		text = re.sub(r"\\\n", " ", open(sys.argv[1]).read())
		lines = [re.sub(r"(^|\s)(#|--hash).*", "", line).strip() for line in text.splitlines()]
		todo = [(r, "") for r in map(Requirement, filter(None, lines))]
		todo += [(Requirement(name), "") for name in ("pip", "setuptools", "wheel")]
		seen = set()
		while todo:
		    need, extra = todo.pop()
		    name = plain(need.name)
		    if name not in have or (need.marker and not need.marker.evaluate({"extra": extra})):
		        continue
		    for wanted in {"", *need.extras}:
		        if (name, wanted) not in seen:
		            seen.add((name, wanted))
		            todo += [(Requirement(r), wanted) for r in have[name].requires or []]
		print("\n".join(sorted(set(have) - {name for name, _ in seen})), end="")
	END
}
