#!/bin/sh
# Checks that dig's ";;" comment lines (e.g. timeouts) do not end up in
# SERVER (find_primary_dns) or DNS_IP (find_dns_ip).
# Run from anywhere: sh tests/dig-comments.sh
set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd)
TMP=$(mktemp -d) || exit 1
URLS="$TMP/urls"
trap 'rm -rf "$TMP"' EXIT
# functions sources $CONF_DIR/ddns-update.conf when it exists; point
# CONF_DIR at an empty temp dir so a host config cannot change the result.
sed "s#^CONF_DIR=.*#CONF_DIR=$TMP#" "$ROOT/functions" > "$TMP/functions"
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

# dig is replaced by a shell function: functions puts /usr/sbin first in
# PATH, so a stub dig in PATH would not be used. CMD=record makes the
# web_query fallback log its URL to $URLS and print nothing, instead of
# querying the network.
# DIG_ANSWER=no makes dig print only timeout lines, as when every try fails.
# $2 = WEB_DNS_LOOKUP (the web fallback is used only when it is true).
run() {
	env -i PATH="$PATH" DIG_ANSWER="$1" WEB_DNS_LOOKUP="$2" HOST=h \
	ZONE=test.zone KEY=/x/k CMD=record URLS="$URLS" sh -c '
		record() { echo "$1" >> "$URLS"; }
		dig() {
			echo ";; communications error to 10.0.0.1#53: timed out"
			echo ";; communications error to 10.0.0.1#53: timed out"
			[ "$DIG_ANSWER" = yes ] || return 9
			case "$*" in
				*soa*) echo "ns1.test.zone. hostmaster.test.zone. 1 2 3 4 5" ;;
				*) echo "192.0.2.7" ;;
			esac
		}
		. "$1" || exit 1
		printf "%s|%s" "$SERVER" "$(find_dns_ip h.test.zone. "$SERVER")"
	' sh "$TMP/functions"
}

out=$(run yes true)
check "SERVER without timeout lines" "ns1.test.zone." "${out%%|*}"
check "DNS_IP without timeout lines" "192.0.2.7" "${out#*|}"

out=$(run no true)
check "SERVER empty when dig only times out" "" "${out%%|*}"
check "DNS_IP empty when dig only times out" "" "${out#*|}"

# Only the timeout run falls back to the web lookup: once for SERVER,
# once for DNS_IP. The lookup must use HTTPS: a spoofed plain-HTTP reply
# could choose the server the updates are sent to.
check "web fallback used twice" "2" "$(grep -c . "$URLS")"
check "web fallback uses https" "0" "$(grep -vc '^https://' "$URLS")"

# Without WEB_DNS_LOOKUP=true no third party is asked (audit L6).
out=$(run no "")
check "no web fallback by default" "2" "$(grep -c . "$URLS")"

exit $fail
