# nodes.sh: the nodes, as lines of NAME SERVER VOTER READY OFF VERSION NETWORK, with - for
# what a node does not have. VOTER is for a member of etcd, OFF for one that takes no
# workloads.
# on its own, as a pipe would hide that the server does not answer
seen=$(/usr/local/bin/k3s kubectl get nodes --request-timeout=10s -o jsonpath='{range .items[*]}{.metadata.name}|{.metadata.labels.node-role\.kubernetes\.io/control-plane}|{.status.conditions[?(@.type=="EtcdIsVoter")].status}|{.status.conditions[?(@.type=="Ready")].status}|{.spec.unschedulable}|{.status.nodeInfo.kubeletVersion}|{.spec.podCIDR}{"\n"}{end}')
printf '%s\n' "$seen" | awk -F'|' '{ for (i = 1; i <= NF; i++) printf "%s%s", ($i == "" ? "-" : $i), (i < NF ? " " : "\n") }'
