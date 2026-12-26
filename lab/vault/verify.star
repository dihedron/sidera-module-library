"""Writes a secret into the KV engine of the lab's OpenBao cluster, then reads
it back through a vault: reference (sidera-vault-plugin) and compares the two
on a host, so that no value leaves the secrets."""

load("@op//cmd", "cmd")

REQUIRES = requires(sidera = "[0.13.0,)", plugins = {"vault": "[0.3.0,)"})

TOOLS = tools(required = ["bao", "grep"])

PARAMS = params(
    bao_token = param.secret(),
    value = param.secret(doc = "what the KV secret must hold"),
)

def main(ctx):
    p = ctx.params
    h = [h for h in ctx.fleet.select("group:bao")][0]
    # an engine just enabled refuses writes for a moment
    retry(lambda: cmd.sh(h, src = "put.sh", secret_env = {"BAO_TOKEN": p.bao_token, "VALUE": p.value}), attempts = 10, delay = "1s")
    # resolved only now, when the operation needs it: the secret is there
    cmd.sh(h, script = 'test "$GOT" = "$VALUE"', secret_env = {"GOT": secret("vault:kv/lab#value"), "VALUE": p.value})
    return "vault:kv/lab#value reads back"
