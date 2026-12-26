# The last change of each server that this host holds of the directory $1.
ldapsearch -Q -LLL -Y EXTERNAL -H ldapi:/// -b "$1" -s base contextCSN 2>/dev/null | sed -n 's/^contextCSN: //p' | sort
