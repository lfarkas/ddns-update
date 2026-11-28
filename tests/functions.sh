#!/bin/sh
# Checks the helpers in ./functions one by one, with the network stubbed.
# Run from anywhere: sh tests/functions.sh
set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd)
TMP=$(mktemp -d) || exit 1
trap 'rm -rf "$TMP"' EXIT
mkdir "$TMP/conf"
# functions sources $CONF_DIR/ddns-update.conf; use an empty temp dir.
# The host name is read from $TMP/hostname instead of the kernel.
sed -e "s#^CONF_DIR=.*#CONF_DIR=$TMP/conf#" \
	-e "s#/proc/sys/kernel/hostname#$TMP/hostname#g" \
	"$ROOT/functions" > "$TMP/functions"
echo h.test.zone > "$TMP/hostname"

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
#   curl, wget: write one argument per line to $T/<name>.args; curl
#               prints $T/curl.out if it exists, else 198.51.100.1
#   logger:     appends its arguments to $T/logger
#   nsupdate:   prints its arguments, reads its input
#   dig, ip:    write their arguments to $T/<name>.args; ip prints
#               $T/ip.out if it exists; dig prints nothing (no record)
#   yes, no:    print "ran yes" / "ran no" (a setting run as a command)
fn() {
	code=$1; shift
	rm -f "$TMP"/*.args "$TMP/logger"
	env -i PATH="$PATH" HOST=h ZONE=test.zone SERVER=127.0.0.1 T="$TMP" "$@" \
		timeout 10 sh -c '
		curl() {
			printf "%s\n" "$@" > "$T/curl.args"
			cat "$T/curl.out" 2>/dev/null || echo 198.51.100.1
		}
		wget() { printf "%s\n" "$@" > "$T/wget.args"; echo 198.51.100.1; }
		logger() { echo "$*" >> "$T/logger"; }
		nsupdate() { echo "nsupdate $*"; cat > /dev/null; }
		dig() { printf "%s\n" "$@" > "$T/dig.args"; }
		ip() { printf "%s\n" "$@" > "$T/ip.args"; cat "$T/ip.out" 2>/dev/null; }
		yes() { echo "ran yes"; }
		no() { echo "ran no"; return 1; }
		. "$0"
		'"$code" "$TMP/functions" 2>&1
}
args() { paste -sd' ' "$TMP/$1.args" 2>/dev/null; }

# M1: USEPROXY=false must reach curl as --noproxy *, without quote marks.
fn 'web_query https://ip.test/' USEPROXY=false > /dev/null
check "M1 USEPROXY=false: curl --noproxy *" "-fsS --max-time 15 --noproxy * https://ip.test/" "$(args curl)"
fn 'web_query https://ip.test/' > /dev/null
check "M1 USEPROXY empty: proxy used" "-fsS --max-time 15 https://ip.test/" "$(args curl)"

# M8: network calls have time limits (the NetworkManager hook waits).
fn 'web_query https://ip.test/' > /dev/null
check "M8 curl has a time limit" "1" "$(args curl | grep -c -- '--max-time 15')"
fn 'web_query https://ip.test/' CMD=wget > /dev/null
check "M8 wget has a time limit" "1" "$(args wget | grep -c -- '-T 15')"
fn 'timeout() { printf "%s\n" "$@" > "$T/timeout.args"; }; web_query https://ip.test/' CMD=links > /dev/null
check "M8 links has a time limit" "15 links -source https://ip.test/" "$(args timeout)"
fn 'find_dns_ip h.test.zone. 127.0.0.1' > /dev/null
check "M8 dig has a time limit" "1" "$(args dig | grep -c '+time=3 +tries=2')"

# L3: a boolean setting must never be run as a command, and a value other
# than true/false keeps the default (yes would run "yes" forever).
out=$(fn 'NEW_IP=10.0.0.1; DNS_IP=; ddns_update || echo "rc=$?"' ALLOW_PRIVATE=yes)
check "L3 ALLOW_PRIVATE=yes: private address still refused" "rc=1" "$out"
check "L3 ALLOW_PRIVATE=yes: refusal logged" "1" "$(grep -c 'Private IP address update not allowed' "$TMP/logger" 2>/dev/null)"
check "L3 EXTERNAL=no: not run" "198.51.100.1" "$(fn 'discover_ip; echo "$NEW_IP"' EXTERNAL=no)"
check "L3 EXTERNAL=no: external lookup used" "-fsS --max-time 15 https://myexternalip.com/raw" "$(args curl)"
fn 'web_query https://ip.test/' USEPROXY=no > /dev/null
check "L3 USEPROXY=no: proxy used" "-fsS --max-time 15 https://ip.test/" "$(args curl)"
fn 'log hello' USE_LOGGER=no > /dev/null
check "L3 USE_LOGGER=no: logger used" "-t ddns-update hello" "$(cat "$TMP/logger" 2>/dev/null)"
out=$(fn 'NEW_IP=10.0.0.1; DNS_IP=; ALLOW_PRIVATE=true; send_update() { echo sent; }; ddns_update' )
check "L3 ALLOW_PRIVATE=true: private address sent" "sent" "$out"

# M7: LOGFILE is appended to; logger never gets -f (it means "read the
# messages from FILE", and fails when FILE is missing).
fn 'log hello' LOGFILE="$TMP/log/ddns.log" > /dev/null
check "M7 LOGFILE: logger without -f" "-t ddns-update hello" "$(cat "$TMP/logger" 2>/dev/null)"
mkdir "$TMP/log"
fn 'log hello' LOGFILE="$TMP/log/ddns.log" > /dev/null
check "M7 LOGFILE: message in the file" "1" "$(grep -c ' hello$' "$TMP/log/ddns.log" 2>/dev/null)"
rm -f "$TMP/log/ddns.log"
fn 'log hello' USE_LOGGER=false LOGFILE="$TMP/log/ddns.log" > /dev/null
check "M7 USE_LOGGER=false: file created" "1" "$(grep -c ' hello$' "$TMP/log/ddns.log" 2>/dev/null)"
check "M7 USE_LOGGER=false: no logger" "" "$(cat "$TMP/logger" 2>/dev/null)"
check "M7 unwritable LOGFILE: run goes on" "after" "$(fn 'log hello; echo after' LOGFILE="$TMP/nodir/ddns.log" 2>/dev/null | tail -1)"
check "M7 no logger, no LOGFILE: stdout" "hello" "$(fn 'log hello' USE_LOGGER=false)"

# M5: the DNS record is looked up with the record type in use.
fn 'find_dns_ip h.test.zone. 127.0.0.1' USE_IPV6=true > /dev/null
check "M5 IPv6: dig asks for AAAA" "1" "$(grep -cx AAAA "$TMP/dig.args" 2>/dev/null)"
fn 'find_dns_ip h.test.zone. 127.0.0.1' > /dev/null
check "M5 IPv4: dig asks for A" "1" "$(grep -cx A "$TMP/dig.args" 2>/dev/null)"

# M5: interface addresses: IPv6 is read whole, only global ones are used.
printf '%s\n' '2: eth0: <UP> mtu 1500' \
	'    inet6 2001:db8::5/64 scope global dynamic noprefixroute' > "$TMP/ip.out"
check "M5 IPv6 interface address" "2001:db8::5" "$(fn get_interface_ip USE_IPV6=true IF=eth0)"
check "M5 ip asks for global addresses" "1" "$(paste -sd' ' "$TMP/ip.args" | grep -c 'scope global$')"
printf '%s\n' '2: eth0: <UP> mtu 1500' \
	'    inet 198.51.100.5/24 brd 198.51.100.255 scope global eth0' > "$TMP/ip.out"
check "M5 IPv4 interface address" "198.51.100.5" "$(fn get_interface_ip IF=eth0)"
rm "$TMP/ip.out"

# L6: no third-party DNS lookup unless WEB_DNS_LOOKUP=true.
fn 'find_dns_ip h.test.zone. 127.0.0.1; find_primary_dns test.zone' > /dev/null
check "L6 default: no web DNS lookup" "" "$(args curl)"

# The web lookup answers "TYPE : value" lines (api.hackertarget.com).
printf '%s\n' 'A : 198.51.100.9' 'AAAA : 2001:db8::9' 'NS : ns2.test.zone.' \
	'SOA : ns1.test.zone. hostmaster.test.zone. 2026112801 10800 3600 604800 3600' > "$TMP/curl.out"
check "L6 web lookup, A record" "198.51.100.9" "$(fn 'find_dns_ip h.test.zone. 127.0.0.1' WEB_DNS_LOOKUP=true)"
check "L6 web lookup uses https" "1" "$(args curl | grep -c ' https://api.hackertarget.com/')"
check "L6 web lookup, AAAA record" "2001:db8::9" "$(fn 'find_dns_ip h.test.zone. 127.0.0.1' WEB_DNS_LOOKUP=true USE_IPV6=true)"
check "L6 web lookup, SOA primary" "ns1.test.zone." "$(fn 'find_primary_dns test.zone' WEB_DNS_LOOKUP=true)"
rm "$TMP/curl.out"

# L1: several legacy K*.private files (after a key rollover) are named
# as the problem; one file is used.
touch "$TMP/conf/Ktest.zone.+165+00001.private"
check "L1 one K* file is used" "nsupdate -t 30 -k $TMP/conf/Ktest.zone.+165+00001.private" \
	"$(fn 'NEW_IP=198.51.100.1; send_update' | grep '^nsupdate')"
touch "$TMP/conf/Ktest.zone.+165+00002.private"
check "L1 two K* files: fails" "rc=1" "$(fn 'NEW_IP=198.51.100.1; send_update || echo "rc=$?"' | tail -1)"
check "L1 two K* files: reason logged" "1" "$(grep -c 'Several key files match' "$TMP/logger" 2>/dev/null)"
rm "$TMP/conf"/K*

# L2: a host name with no dot gives no zone (not ZONE=<host name>), and
# the update is refused with a clear error, before any lookup.
echo myhost > "$TMP/hostname"
check "L2 no dot: HOST" "myhost" "$(fn 'echo "$HOST"' HOST= ZONE=)"
check "L2 no dot: ZONE empty" "" "$(fn 'echo "$ZONE"' HOST= ZONE=)"
check "L2 no dot: update refused, nothing looked up" "rc=1" "$(fn 'discover_ip() { echo looked up; }; send_update() { echo sent; }; discover_update || echo "rc=$?"' HOST= ZONE=)"
check "L2 no dot: reason logged" "1" "$(grep -c 'No zone' "$TMP/logger" 2>/dev/null)"
echo myhost.example.org > "$TMP/hostname"
check "L2 FQDN host name: ZONE" "example.org" "$(fn 'echo "$ZONE"' HOST= ZONE=)"

exit $fail
