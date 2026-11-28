#!/bin/sh
# Checks that dig's ";;" comment lines (e.g. timeouts) do not end up in
# SERVER (find_primary_dns) or DNS_IP (find_dns_ip).
# Run from anywhere: sh tests/dig-comments.sh
set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd)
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

# dig and web_query are replaced by shell functions: functions puts
# /usr/sbin first in PATH, so a stub dig in PATH would not be used, and
# web_query would otherwise query the network.
# DIG_ANSWER=no makes dig print only timeout lines, as when every try fails.
run() {
	DIG_ANSWER="$1" HOST=h ZONE=test.zone KEY=/x/k \
	sh -c '
		dig() {
			echo ";; communications error to 10.0.0.1#53: timed out"
			echo ";; communications error to 10.0.0.1#53: timed out"
			[ "$DIG_ANSWER" = yes ] || return 9
			case "$*" in
				*soa*) echo "ns1.test.zone. hostmaster.test.zone. 1 2 3 4 5" ;;
				*) echo "192.0.2.7" ;;
			esac
		}
		web_query() { :; }
		. "$1" || exit 1
		printf "%s|%s" "$SERVER" "$(find_dns_ip h.test.zone. "$SERVER")"
	' sh "$ROOT/functions"
}

out=$(run yes)
check "SERVER without timeout lines" "ns1.test.zone." "${out%%|*}"
check "DNS_IP without timeout lines" "192.0.2.7" "${out#*|}"

out=$(run no)
check "SERVER empty when dig only times out" "" "${out%%|*}"
check "DNS_IP empty when dig only times out" "" "${out#*|}"

exit $fail
