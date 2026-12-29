# forget.sh NAME: removes what apt keeps about the repository NAME.sources, so
# that it is asked again, and refresh.sh knows if that failed: apt goes on with
# the old lists then.
apt-get --print-uris -o Dir::Etc::sourcelist="/etc/apt/sources.list.d/$1.sources" -o Dir::Etc::sourceparts=- update |
	sed -n "s/^'[^']*' \([^ ]*InRelease\) .*/\1/p" |
	while read -r name; do
		name=/var/lib/apt/lists/$name
		rm -f -- "$name" "${name%InRelease}Release" "${name%InRelease}Release.gpg"
	done
