# versions.sh CONFIG SCOPE MEMBER BIN: the versions of a member, a line each:
# PostgreSQL that runs, PostgreSQL that is installed, Patroni that runs,
# Patroni that is installed. Patroni itself tells what runs, over its REST API.
all=$(patronictl -c "$1" version "$2" "$3")
running=$(printf '%s\n' "$all" | grep "^ *$3: ")
installed=$(PATH="$4:$PATH" postgres --version)
number() { sed -n "s/.*$1 \([0-9][0-9.]*\).*/\1/p" | sed -n 1p; }
printf '%s\n' "$running" | number PostgreSQL
printf '%s\n' "$installed" | number '(PostgreSQL)'
printf '%s\n' "$running" | number Patroni
printf '%s\n' "$all" | number version
