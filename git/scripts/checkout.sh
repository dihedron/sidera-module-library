# checkout.sh URL DEST REF DISCARD SUBMODULES: DEST is a checkout of the commit that REF
# is in the repository at URL now. It runs as the account that the files belong to.
#
# NAME and TOKEN are what an https address asks for, KEY is the private key for an ssh
# address, and HOSTS the line of known_hosts for its server.

# g ARGUMENT...: git, without hooks and what else could be told to run something, and
# with the two kinds of address only. The token stays in the environment, and is given
# to this server alone.
g() {
	if [ -n "${TOKEN:-}" ]; then
		server=$(printf '%s\n' "$url" | cut -d/ -f1-3)
		# shellcheck disable=SC2016 # for the sh that git starts
		set -- -c credential.helper= -c "credential.$server.helper="'!f() { [ "$1" != get ] || printf "username=%s\npassword=%s\n" "$NAME" "$TOKEN"; }; f' "$@"
	fi
	git -c core.hooksPath=/dev/null -c core.fsmonitor=false -c http.sslVerify=true "$@"
}

# prepare ARGUMENTS: names them, and sets how git connects
prepare() {
	url=$1 dest=$2 ref=$3 discard=$4 submodules=$5 work=
	case $ref in
	refs/*) tag=$ref branch=$ref ;;
	*) tag=refs/tags/$ref branch=refs/heads/$ref ;;
	esac
	cd /
	export GIT_ALLOW_PROTOCOL=https:ssh GIT_TERMINAL_PROMPT=0
	if [ -n "${HOSTS:-}" ]; then
		work=$(sr_mktemp -d)
		trap 'rm -rf -- "${work:?}"' EXIT
		printf '%s\n' "$HOSTS" >"$work/hosts"
		GIT_SSH_COMMAND="ssh -o BatchMode=yes -o StrictHostKeyChecking=yes -o UserKnownHostsFile=$work/hosts -o GlobalKnownHostsFile=/dev/null"
		if [ -n "${KEY:-}" ]; then
			(umask 077 && printf '%s\n' "$KEY" >"$work/key")
			GIT_SSH_COMMAND="$GIT_SSH_COMMAND -i $work/key -o IdentitiesOnly=yes"
		fi
		export GIT_SSH_COMMAND
	fi
}

# wanted: the commit that REF is in the repository
wanted() {
	case $ref in
	*[!0-9a-f]*) ;;
	*)
		case ${#ref} in
		40 | 64)
			printf '%s\n' "$ref"
			return
			;;
		esac
		;;
	esac
	list=$(g ls-remote -- "$url" "$tag" "$tag^{}" "$branch") || sr_fail "cannot read $url: see the message of Git" unavailable
	# the commit of a tag with a message has a line of its own, with ^{}
	found=$(printf '%s\n' "$list" | tag=$tag branch=$branch awk '
		$2 == ENVIRON["tag"] && t == "" { t = $1 }
		$2 == ENVIRON["tag"] "^{}" { t = $1 }
		$2 == ENVIRON["branch"] && $2 != ENVIRON["tag"] { b = $1 }
		END { if (t != "" && b != "") print "both"; else print t b }')
	case $found in
	'') sr_fail "$url has no tag and no branch $ref; a commit needs all its 40 characters" not_found ;;
	both) sr_fail "$ref is a tag and a branch: write refs/tags/$ref or refs/heads/$ref" precondition ;;
	esac
	printf '%s\n' "$found"
}

# head: the commit that is checked out, or nothing
head() { [ ! -d "$dest/.git" ] || git -C "$dest" rev-parse -q --verify HEAD 2>/dev/null || true; }

# changes: the files that Git tracks and that differ from their commit
changes() {
	g -C "$dest" status --porcelain --untracked-files=no --ignore-submodules=all
	if [ "$submodules" = yes ]; then
		# shellcheck disable=SC2016 # for the sh that git starts
		g -C "$dest" submodule --quiet foreach --recursive 'git status --porcelain --untracked-files=no --ignore-submodules=all | sed "s|^\(...\)|\1$displaypath/|"'
	fi
}

# whole: the submodules are at the commits that the checkout names
whole() { [ "$submodules" != yes ] || ! g -C "$dest" submodule status --recursive | grep -q '^[^ ]'; }

check() {
	sr_have git || return 1
	prepare "$@"
	have=$(head) want=
	# what apply has just done holds, even if the branch has moved again since
	if [ -f "$dest/.git/sidera-done" ]; then
		read -r then_ commit <"$dest/.git/sidera-done" || true
		rm -f -- "$dest/.git/sidera-done"
		[ "$(($(date +%s) - ${then_:-0}))" -gt 60 ] || want=$commit
	fi
	[ -n "$want" ] || want=$(wanted)
	if [ "$have" != "$want" ]; then
		sr_log "$dest: from ${have:-nothing} to $want"
		return 1
	fi
	[ "$(g -C "$dest" config --get remote.origin.url)" = "$url" ] && [ -z "$(changes)" ] && whole
}

apply() {
	prepare "$@"
	[ -d "$dest" ] || mkdir -- "$dest"
	[ -w "$dest" ] || sr_fail "$(id -un) may not write in $dest" permission
	if [ ! -d "$dest/.git" ]; then
		[ -z "$(ls -A "$dest")" ] || sr_fail "$dest is no checkout, and not empty" precondition
		git init -q --template= "$dest" 2>/dev/null
	fi
	have=$(head)
	origin=$(g -C "$dest" config --get remote.origin.url) || origin=
	if [ -z "$origin" ] && [ -z "$have" ]; then
		g -C "$dest" remote add origin "$url"
	elif [ "$origin" != "$url" ]; then
		sr_fail "$dest is a checkout of another address than $url" precondition
	fi
	if [ -n "$have" ]; then
		changed=$(changes)
		if [ -n "$changed" ] && [ "$discard" != yes ]; then
			sr_fail "$dest has files that were changed on the host, and discard = True throws the changes away: $(printf '%s\n' "$changed" | sed 's/^...//' | sed -n 1,10p | awk '{ printf "%s%s", (NR > 1 ? ", " : ""), $0 }')" precondition
		fi
	fi
	want=$(wanted)
	fetch
	if [ -n "$have" ]; then
		if [ -z "$(g -C "$dest" for-each-ref --contains "$have" refs/remotes refs/tags refs/sidera)" ] && [ "$discard" != yes ]; then
			sr_fail "$dest has the commit $have, which was made on the host, and discard = True leaves it behind" precondition
		fi
		if [ -n "$changed" ]; then
			g -C "$dest" reset -q --hard
			# shellcheck disable=SC2016
			[ "$submodules" != yes ] || g -C "$dest" submodule --quiet foreach --recursive 'git reset -q --hard'
		fi
	fi
	g -C "$dest" checkout -q --detach --no-overwrite-ignore "$want"
	g -C "$dest" update-ref refs/sidera/checkout "$want"
	if [ "$submodules" = yes ]; then
		g -C "$dest" submodule --quiet sync --recursive
		g -C "$dest" submodule --quiet update --init --recursive
	fi
	printf '%s %s\n' "$(date +%s)" "$want" >"$dest/.git/sidera-done"
}

# fetch: gets the commit, if it is not there yet
fetch() {
	! has || return 0
	case $ref in
	"$want")
		# a server may refuse a commit by its name: then all it has
		g -C "$dest" fetch -q --no-tags origin "$want" 2>/dev/null ||
			g -C "$dest" fetch -q --no-tags origin '+refs/heads/*:refs/remotes/origin/*' '+refs/tags/*:refs/tags/*'
		;;
	refs/*) g -C "$dest" fetch -q --no-tags origin "$ref" ;;
	*) g -C "$dest" fetch -q --no-tags origin "$tag" 2>/dev/null || g -C "$dest" fetch -q --no-tags origin "$branch" ;;
	esac
	has || sr_fail "$url does not give the commit $want" not_found
}

# has: the commit is on the host
has() { g -C "$dest" cat-file -e "$want^{commit}" 2>/dev/null; }
