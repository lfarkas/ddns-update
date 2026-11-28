#!/bin/sh
# Checks the NetworkManager hook 50-ddns-update (audit M8):
# - an event that cannot change the address ends before functions is
#   sourced (sourcing may look the zone's DNS server up),
# - with IF empty (the shipped config) any interface runs the update,
# - with IF set only that interface does; an event on another one ends
#   before functions is sourced, too.
# Run from anywhere: sh tests/hook.sh
set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd)
TMP=$(mktemp -d) || exit 1
trap 'rm -rf "$TMP"' EXIT
sed -e "s#/usr/libexec/ddns-update/functions#$TMP/functions#" \
	-e "s#/etc/ddns-update/ddns-update.conf#$TMP/ddns-update.conf#" \
	"$ROOT/50-ddns-update" > "$TMP/50-ddns-update"
# The functions stub records that it was sourced and that the update ran.
cat > "$TMP/functions" <<'EOF'
echo sourced >> "$T/calls"
logger() { :; }
discover_update() { echo update >> "$T/calls"; }
EOF

fail=0

# $1 = case name, $2 = expected, $3 = got
check() {
	if [ "$3" = "$2" ]; then
		echo "ok   $1"
	else
		echo "FAIL $1: expected '$2', got '$3'"
		fail=1
	fi
}

# $1 = configured IF, $2 = interface, $3 = action; prints what ran.
hook() {
	rm -f "$TMP/calls"
	echo "IF=$1" > "$TMP/ddns-update.conf"
	env -i PATH="$PATH" T="$TMP" sh -e "$TMP/50-ddns-update" "$2" "$3" > /dev/null 2>&1
	paste -sd' ' "$TMP/calls" 2>/dev/null
}

check "M8 down event: functions not sourced" "" "$(hook "" eth0 down)"
check "M8 IF empty: any interface updates" "sourced update" "$(hook "" enp3s0 up)"
check "M8 IF empty: vpn-up updates" "sourced update" "$(hook "" tun0 vpn-up)"
check "M8 IF=eth0: other interface: functions not sourced" "" "$(hook eth0 enp3s0 up)"
check "M8 IF=eth0: eth0 dhcp4-change updates" "sourced update" "$(hook eth0 eth0 dhcp4-change)"
# A new DHCPv6 lease can change the address that USE_IPV6=true publishes.
check "M8 IF=eth0: eth0 dhcp6-change updates" "sourced update" "$(hook eth0 eth0 dhcp6-change)"

exit $fail
