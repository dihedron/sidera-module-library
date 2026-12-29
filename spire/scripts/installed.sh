# installed.sh: the version of the program $1 in use; nothing without it
link=$(readlink "/usr/local/bin/$1") || exit 0
link=${link#/opt/spire-}
echo "${link%%/*}"
