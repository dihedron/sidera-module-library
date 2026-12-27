# outdated.sh: prints "outdated" if the slapd of the service runs a program that
# a newer package has replaced. Linux says so of a program whose file is gone.
for f in /proc/[0-9]*/exe; do
	case $(readlink "$f" 2>/dev/null) in
	*/slapd" (deleted)" | */slapd.apk*)
		echo outdated
		break
		;;
	esac
done
