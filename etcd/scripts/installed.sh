# installed.sh: the version of etcd on the host, or nothing
[ ! -x /usr/local/bin/etcd ] || /usr/local/bin/etcd --version | sed -n 's/^etcd Version: //p'
