# remove.sh DIR: deletes the configuration and the programs

check() { [ ! -e /etc/identity-guard ] && [ ! -e /var/lib/identity-guard ] && [ ! -e "$1" ]; }

apply() { rm -rf -- "${1:?}" /etc/identity-guard /var/lib/identity-guard /var/cache/identity-guard; }
