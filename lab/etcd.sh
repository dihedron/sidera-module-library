# etcd.sh ADDRESS: the member there answers over TLS, with a certificate only
tls=/etc/etcd/tls
export PATH="$PATH:/usr/local/bin"
etcdctl --endpoints "https://$1:2379" --cacert $tls/ca.crt --cert $tls/server.crt --key $tls/server.key endpoint health
! etcdctl --endpoints "https://$1:2379" --cacert $tls/ca.crt --command-timeout 3s endpoint health 2>/dev/null || {
	echo "etcd lets in a client without a certificate" >&2
	exit 1
}
! etcdctl --endpoints "http://$1:2379" --command-timeout 3s endpoint health 2>/dev/null || {
	echo "etcd answers in the clear" >&2
	exit 1
}
