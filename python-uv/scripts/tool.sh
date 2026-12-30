# tool.sh NAME VERSION PYTHON: a program of Python for all accounts, in /usr/local/bin,
# with an environment of its own in /opt/uv/tools. Without a VERSION it is not there.
prepare() {
	name=$1 version=$2 python=$3
	cd /
	export UV_TOOL_DIR=/opt/uv/tools UV_TOOL_BIN_DIR=/usr/local/bin UV_PYTHON_INSTALL_DIR=/opt/uv/python
	export UV_NO_CACHE=1 UV_NO_PROGRESS=1 UV_SYSTEM_CERTS=1
	at=$UV_TOOL_DIR/$name
	if [ -n "$python" ]; then
		export UV_PYTHON="$python" UV_PYTHON_PREFERENCE=system
	else
		export UV_PYTHON_DOWNLOADS=never UV_PYTHON_PREFERENCE=only-system
	fi
}

# right: the tool has the version, and its Python starts and is the one asked for
right() {
	[ -x "$at/bin/python" ] || return 1
	have=$(PATH="$at/bin:$PATH" python -I -c 'import sys; print("%d.%d.%d" % sys.version_info[:3])' 2>/dev/null) || return 1
	[ -d "$at/lib/python${have%.*}" ] || return 1
	case $have. in
	"$python".*) ;;
	*) [ -z "$python" ] || return 1 ;;
	esac
	uv tool list 2>/dev/null | grep -qxF -e "$name v$version"
}

check() {
	prepare "$@"
	if [ -z "$version" ]; then
		[ ! -e "$at" ]
	else
		sr_have uv && right
	fi
}

apply() {
	prepare "$@"
	if [ -z "$version" ]; then
		uv tool uninstall -q "$name" >&2
	else
		uv tool install -q --no-build --reinstall "$name==$version" >&2
	fi
}
