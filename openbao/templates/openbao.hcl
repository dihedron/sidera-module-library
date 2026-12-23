ui            = {{.ui}}
disable_mlock = true
cluster_name  = "{{.cluster_name}}"
api_addr      = "https://{{.address}}:{{.api_port}}"
cluster_addr  = "https://{{.address}}:{{.cluster_port}}"

storage "raft" {
  path    = "/opt/openbao/data"
  node_id = "{{.name}}"
{{- range .peers}}

  retry_join {
    leader_api_addr     = "https://{{.}}:{{$.api_port}}"
    leader_ca_cert_file = "/opt/openbao/tls/ca.crt"
  }
{{- end}}
}

listener "tcp" {
  address         = "0.0.0.0:{{.api_port}}"
  cluster_address = "0.0.0.0:{{.cluster_port}}"
  tls_cert_file   = "/opt/openbao/tls/tls.crt"
  tls_key_file    = "/opt/openbao/tls/tls.key"
  tls_min_version = "tls12"
}
