# how.sh: how this connection signed in, as sshd tells with ExposeAuthInfo: "none" if it
# does not, or a line for each method, such as "publickey ssh-ed25519-cert-v01@openssh.com"
if [ -n "${SSH_USER_AUTH:-}" ] && [ -r "$SSH_USER_AUTH" ]; then
	awk '{ print $1, $2 }' "$SSH_USER_AUTH"
else
	echo none
fi
