# The KV version 2 engine at kv/, enabled once, and the secret kv/lab.
export BAO_ADDR=https://127.0.0.1:8200 BAO_CACERT=/opt/openbao/tls/ca.crt
bao secrets list -format=json | grep -q '"kv/"' || bao secrets enable -path=kv kv-v2 >/dev/null
printf %s "$VALUE" | bao kv put -mount=kv lab value=- >/dev/null
