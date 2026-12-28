#!/bin/sh
# devstack-network GATEWAY/PREFIX RANGE: gives DevStack's public bridge its
# address, and lets its network out through the address of this machine. What is
# there already stays.
set -eu
# Open vSwitch makes the bridge again a moment after it starts
n=0
until ip link show br-ex >/dev/null 2>&1; do
	n=$((n + 1))
	[ "$n" -le 60 ] || { echo "no bridge br-ex after a minute" >&2; exit 1; }
	sleep 1
done
ip addr replace "$1" dev br-ex
ip link set br-ex up
sysctl -qw net.ipv4.ip_forward=1
out=$(ip -4 route show default | sed -n 's/.* dev \([^ ]*\).*/\1/p' | head -n 1)
iptables -t nat -C POSTROUTING -o "$out" -s "$2" -j MASQUERADE 2>/dev/null ||
	iptables -t nat -A POSTROUTING -o "$out" -s "$2" -j MASQUERADE
