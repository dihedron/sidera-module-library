# token.sh FILE: fails when a node has another token than TOKEN in the file FILE.
# k3s takes a new one, and then refuses to start the next time: its database still has
# the old one.
check() {
	[ -f "$1" ] || return 0
	case $(cat "$1") in
	"$TOKEN" | *:"$TOKEN") ;;
	*) return 1 ;;
	esac
}
apply() { sr_fail "another token than the one that the cluster was made with" precondition; }
