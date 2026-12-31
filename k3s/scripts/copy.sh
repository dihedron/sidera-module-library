# copy.sh VERSION: a copy of the SQLite database, as it was before VERSION. k3s is stopped.
db=/var/lib/rancher/k3s/server/db
check() { [ -d "$db-before-$1" ]; }
apply() {
	# whole, or not there at all
	cp -a "$db" "$db-before-$1.new"
	mv "$db-before-$1.new" "$db-before-$1"
}
