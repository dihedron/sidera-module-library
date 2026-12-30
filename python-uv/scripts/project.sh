# project.sh DEST PYTHON BUILD GROUPS EXTRAS INDEX USER: DEST/.venv is what DEST/uv.lock
# says. It runs as the account that it belongs to. GROUPS and EXTRAS have blanks between
# them. USER and PASSWORD are for the index that pyproject.toml calls INDEX.

# prepare ARGUMENTS: the settings of uv, and in the variables the options of sync
prepare() {
	dest=$1 python=$2 build=$3 groups=$4 extras=$5 index=$6 user=$7
	[ "$(id -u)" != 0 ] || sr_fail "uv does not run as root here: name the account that the project belongs to" precondition
	cd /
	# nothing is left in the home of the account
	export UV_NO_CACHE=1 UV_NO_PROGRESS=1 UV_SYSTEM_CERTS=1
	unset VIRTUAL_ENV UV_PROJECT_ENVIRONMENT
	if [ -n "$python" ]; then
		export UV_PYTHON="$python" UV_PYTHON_PREFERENCE=system
	else
		export UV_PYTHON_DOWNLOADS=never UV_PYTHON_PREFERENCE=only-system
	fi
	[ "$build" = yes ] || export UV_NO_BUILD=1
}

# sync OPTION...: uv sync, with the options of the project
sync() {
	case " $groups " in
	*' dev '*) ;;
	*) set -- "$@" --no-dev ;;
	esac
	# the names have neither blanks nor other signs of the shell
	for name in $groups; do set -- "$@" --group "$name"; done
	for name in $extras; do set -- "$@" --extra "$name"; done
	uv sync --project "$dest" --locked "$@"
}

check() {
	sr_have uv || return 1
	prepare "$@"
	[ -d "$dest/.venv" ] && sync --offline --check >/dev/null 2>&1
}

apply() {
	prepare "$@"
	for file in pyproject.toml uv.lock; do
		[ -f "$dest/$file" ] || sr_fail "$dest has no $file" precondition
	done
	if [ -n "$index" ]; then
		# uv looks for the user of an index in variables with its name
		name=$(printf '%s\n' "$index" | awk '{ gsub(/[^A-Za-z0-9]/, "_"); print toupper($0) }')
		export "UV_INDEX_${name}_USERNAME=$user" "UV_INDEX_${name}_PASSWORD=$PASSWORD"
	fi
	unset PASSWORD
	sync >&2
}
