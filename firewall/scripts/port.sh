# port.sh present|absent PORT PROTOCOL SOURCE ZONE: one rule in the firewall that
# runs. PORT may be FIRST-LAST; SOURCE and ZONE may be empty.

# find: which firewall runs. If none does, a rule would only seem to protect.
find_firewall() {
	# systemd first: firewall-cmd may wait ten seconds for a firewalld that is off
	if systemctl is-active firewalld.service >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then
		firewall=firewalld
	elif sr_have ufw && ufw status | grep -qx "Status: active"; then
		firewall=ufw
		[ -z "$5" ] || sr_fail "ufw has no zones" unsupported
	else
		sr_fail "neither firewalld nor ufw runs on this host" precondition
	fi
}

# firewalld add|remove|query PORT PROTOCOL SOURCE ZONE [--permanent]
firewalld() {
	if [ -z "$4" ]; then
		set -- "--$1-port=$2/$3" "$5" "${6:-}"
	else
		family=ipv4
		case $4 in *:*) family=ipv6 ;; esac
		set -- "--$1-rich-rule=rule family=\"$family\" source address=\"$4\" port port=\"$2\" protocol=\"$3\" accept" "$5" "${6:-}"
	fi
	firewall-cmd -q ${2:+"--zone=$2"} ${3:+"$3"} "$1"
}

# rule PORT PROTOCOL SOURCE: the rule as ufw writes it
rule() {
	port=$(printf '%s' "$1" | tr - :)
	if [ -z "$3" ]; then
		echo "allow $port/$2"
	else
		echo "allow from $3 to any port $port proto $2"
	fi
}

# check: whether the rule is there, or is not, now and for the next start
check() {
	want=$1
	find_firewall "$@"
	shift
	if [ "$firewall" = ufw ]; then
		if ufw show added | grep -qxF -e "ufw $(rule "$@")"; then is=present; else is=absent; fi
		[ "$is" = "$want" ]
		return
	fi
	for when in "" --permanent; do
		if firewalld query "$@" "$when"; then is=present; else is=absent; fi
		[ "$is" = "$want" ] || return 1
	done
}

apply() {
	want=$1
	find_firewall "$@"
	shift
	if [ "$firewall" = ufw ]; then
		words=$(rule "$@")
		[ "$want" = present ] || words="delete $words"
		# shellcheck disable=SC2086 # the words of a command, which hold no blanks
		ufw $words
		return
	fi
	for when in "" --permanent; do
		if [ "$want" = present ]; then
			firewalld query "$@" "$when" || firewalld add "$@" "$when"
		else
			! firewalld query "$@" "$when" || firewalld remove "$@" "$when"
		fi
	done
}
