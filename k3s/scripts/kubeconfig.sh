# kubeconfig.sh ADDRESS FILE: the administrator's kubeconfig for a computer elsewhere
umask 077
sed "s|https://127\.0\.0\.1:6443|https://$1:6443|" /etc/rancher/k3s/k3s.yaml >"$2"
