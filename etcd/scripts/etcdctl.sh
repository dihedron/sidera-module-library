# etcdctl.sh ENDPOINTS TLS ARGS: etcdctl with a member's own certificate
e=$1 tls=$2
shift 2
/usr/local/bin/etcdctl --endpoints "$e" --cacert "$tls/ca.crt" --cert "$tls/server.crt" --key "$tls/server.key" "$@"
