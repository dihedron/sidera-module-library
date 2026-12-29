# The packages that were installed for others which are gone, a line each.
plan=$(apt-get -s autoremove)
printf '%s\n' "$plan" | sed -n 's/^Remv \([^ ]*\) .*/\1/p'
