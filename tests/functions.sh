#!/bin/sh
# Checks the helpers in ./functions one by one, with the network stubbed.
# Run from anywhere: sh tests/functions.sh
set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd)
TMP=$(mktemp -d) || exit 1
trap 'rm -rf "$TMP"' EXIT
mkdir "$TMP/conf"
# functions sources $CONF_DIR/ddns-update.conf; use an empty temp dir.
sed "s#^CONF_DIR=.*#CONF_DIR=$TMP/conf#" "$ROOT/functions" > "$TMP/functions"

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

# $1 = shell code run after sourcing functions; the rest are VAR=value
# settings. env -i: the caller's environment cannot change the result.
# HOST, ZONE and SERVER are set, so sourcing sends no DNS query. Stubs are
# shell functions (functions puts /usr/sbin first in PATH):
#   curl, wget: write one argument per line to $T/<name>.args
#   logger:     appends its arguments to $T/logger
#   dig, ip:    print nothing (no record, no interface address)
#   yes, no:    print "ran yes" / "ran no" (a setting run as a command)
fn() {
	code=$1; shift
	rm -f "$TMP"/*.args "$TMP/logger"
	env -i PATH="$PATH" HOST=h ZONE=test.zone SERVER=127.0.0.1 T="$TMP" "$@" \
		timeout 10 sh -c '
		curl() { printf "%s\n" "$@" > "$T/curl.args"; echo 198.51.100.1; }
		wget() { printf "%s\n" "$@" > "$T/wget.args"; echo 198.51.100.1; }
		logger() { echo "$*" >> "$T/logger"; }
		dig() { :; }
		ip() { :; }
		yes() { echo "ran yes"; }
		no() { echo "ran no"; return 1; }
		. "$0"
		'"$code" "$TMP/functions" 2>&1
}
args() { paste -sd' ' "$TMP/$1.args" 2>/dev/null; }

# M1: USEPROXY=false must reach curl as --noproxy *, without quote marks.
fn 'web_query https://ip.test/' USEPROXY=false > /dev/null
check "M1 USEPROXY=false: curl --noproxy *" "-fsS --noproxy * https://ip.test/" "$(args curl)"
fn 'web_query https://ip.test/' > /dev/null
check "M1 USEPROXY empty: proxy used" "-fsS https://ip.test/" "$(args curl)"

# L3: a boolean setting must never be run as a command, and a value other
# than true/false keeps the default (yes would run "yes" forever).
out=$(fn 'NEW_IP=10.0.0.1; DNS_IP=; ddns_update || echo "rc=$?"' ALLOW_PRIVATE=yes)
check "L3 ALLOW_PRIVATE=yes: private address still refused" "rc=1" "$out"
check "L3 ALLOW_PRIVATE=yes: refusal logged" "1" "$(grep -c 'Private IP address update not allowed' "$TMP/logger" 2>/dev/null)"
check "L3 EXTERNAL=no: not run" "198.51.100.1" "$(fn 'discover_ip; echo "$NEW_IP"' EXTERNAL=no)"
check "L3 EXTERNAL=no: external lookup used" "-fsS https://myexternalip.com/raw" "$(args curl)"
fn 'web_query https://ip.test/' USEPROXY=no > /dev/null
check "L3 USEPROXY=no: proxy used" "-fsS https://ip.test/" "$(args curl)"
fn 'log hello' USE_LOGGER=no > /dev/null
check "L3 USE_LOGGER=no: logger used" "-t ddns-update hello" "$(cat "$TMP/logger" 2>/dev/null)"
out=$(fn 'NEW_IP=10.0.0.1; DNS_IP=; ALLOW_PRIVATE=true; send_update() { echo sent; }; ddns_update' )
check "L3 ALLOW_PRIVATE=true: private address sent" "sent" "$out"

exit $fail
