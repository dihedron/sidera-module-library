# Succeeds when something listens on $1:$2, whatever it answers: curl's 6, 7 and
# 28 are no address, no connection and no answer in time.
rc=0
curl -s -o /dev/null --connect-timeout 5 --max-time 10 "https://$1:$2/" || rc=$?
case $rc in
6 | 7 | 28)
	echo "cannot connect to $1:$2" >&2
	exit 1
	;;
esac
