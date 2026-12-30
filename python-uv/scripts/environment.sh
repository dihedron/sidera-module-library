# environment.sh DEST TEXT PYTHON HASHES BUILD INDEX USER: DEST is an environment of
# Python with the packages of TEXT, the lines of a file of requirements, and with what
# those need. It runs as the account that it belongs to. PASSWORD is the one of USER.
#
# DEST/.sidera holds the checksum of TEXT and what was installed then. If both still
# hold, the index is not asked.

prepare() {
	dest=$1 text=$2 python=$3 hashes=$4 build=$5 index=$6 user=$7
	[ "$(id -u)" != 0 ] || sr_fail "uv does not run as root here: name the account that the environment belongs to" precondition
	cd /
	# nothing is left in the home of the account
	export UV_NO_CACHE=1 UV_NO_PROGRESS=1
	unset VIRTUAL_ENV
	if [ -n "$python" ]; then
		export UV_PYTHON_PREFERENCE=system
	else
		export UV_PYTHON_DOWNLOADS=never UV_PYTHON_PREFERENCE=only-system
	fi
}

# state: what would be in DEST/.sidera now
state() {
	printf '%s\n' "$text" | sr_sha256 /dev/stdin
	uv pip freeze -q --python "$dest"
}

# starts: the environment is there, with the version that is asked for, or that of the
# host. After an upgrade of that one its packages are in a directory that Python does
# not look at.
starts() {
	[ -f "$dest/pyvenv.cfg" ] && [ -x "$dest/bin/python" ] || return 1
	have=$(PATH="$dest/bin:$PATH" python -I -c 'import sys; print("%d.%d.%d" % sys.version_info[:3])' 2>/dev/null) || return 1
	[ -d "$dest/lib/python${have%.*}" ] || return 1
	case $have. in
	"$python".*) ;;
	*) [ -z "$python" ] ;;
	esac
}

check() {
	sr_have uv || return 1
	prepare "$@"
	starts && [ -f "$dest/.sidera" ] && [ "$(cat "$dest/.sidera")" = "$(state)" ]
}

apply() {
	prepare "$@"
	if ! starts; then
		if [ -e "$dest" ] && [ ! -f "$dest/pyvenv.cfg" ] && [ -n "$(ls -A "$dest")" ]; then
			sr_fail "$dest is no environment of Python, and not empty" precondition
		fi
		# uv would remove the directory too, which the account may not be able to make again
		if [ -f "$dest/pyvenv.cfg" ]; then
			find "$dest" -mindepth 1 -delete
		fi
		uv venv -q --python "${python:-3}" "$dest" >&2
	fi
	work=$(sr_mktemp -d)
	trap 'rm -rf -- "${work:?}"' EXIT
	printf '%s\n' "$text" >"$work/requirements.txt"
	if [ -n "$index" ]; then
		if [ -n "$user" ]; then
			# in the environment only: other accounts see the arguments
			index="https://$(encoded "$user"):$(encoded "$PASSWORD")@${index#https://}"
		fi
		export UV_DEFAULT_INDEX="$index" UV_SYSTEM_CERTS=1
	fi
	unset PASSWORD
	set -- --exact -r "$work/requirements.txt"
	[ "$hashes" != yes ] || set -- "$@" --require-hashes
	[ "$build" = yes ] || set -- "$@" --no-build
	uv pip install -q --python "$dest" "$@" >&2
	state >"$work/state"
	cat "$work/state" >"$dest/.sidera"
}

# encoded TEXT: as it is written in an address
encoded() { printf '%s' "$1" | od -An -v -tx1 | sed 's/[^0-9a-f]//g; s/../%&/g' | awk '{ printf "%s", $0 }'; }
