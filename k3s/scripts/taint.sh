# taint.sh NODE yes|no: keeps workloads off a server, or lets them in
t=CriticalAddonsOnly=true:NoExecute
check() {
	has=$(/usr/local/bin/k3s kubectl get node "$1" -o jsonpath='{.spec.taints[?(@.key=="CriticalAddonsOnly")].effect}') || return 1
	[ "$has" = "$([ "$2" = yes ] && echo NoExecute || :)" ]
}
apply() {
	if [ "$2" = yes ]; then
		/usr/local/bin/k3s kubectl taint node "$1" "$t" --overwrite
	else
		/usr/local/bin/k3s kubectl taint node "$1" CriticalAddonsOnly-
	fi
}
