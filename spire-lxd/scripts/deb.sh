# deb.sh: has the version $2 of the package $1 installed, from the file $3

# check: whether that version is there
check() { [ "$(dpkg-query -W -f '${Status} ${Version}' "$1" 2>/dev/null)" = "install ok installed $2" ]; }

# apply: installs it, also over another version
apply() { dpkg -i "$3"; }
