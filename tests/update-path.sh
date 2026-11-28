#!/bin/sh
# Checks the update path of functions and ddns-update:
# - the discovered address is validated before nsupdate sees it (no
#   newline or other text can add nsupdate commands),
# - the default IP lookup uses HTTPS and curl -fsS,
# - ddns-update -d looks the address up again on every pass,
# - a failed nsupdate is logged and does not stop ddns-update -d.
# Run from anywhere: sh tests/update-path.sh
set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd)
TMP=$(mktemp -d) || exit 1
trap 'rm -rf "$TMP"' EXIT
mkdir "$TMP/conf"
: > "$TMP/conf/test.zone.key"
# Use copies: functions sources $CONF_DIR/ddns-update.conf, and ddns-update
# sources /usr/libexec/ddns-update/functions and writes /run/ddns-update.
mkdir "$TMP/run"
sed -e "s#^CONF_DIR=.*#CONF_DIR=$TMP/conf#" -e "s#^RUN_DIR=.*#RUN_DIR=$TMP/run#" \
	"$ROOT/functions" > "$TMP/functions"
sed "s#/usr/libexec/ddns-update/functions#$TMP/functions#" \
	"$ROOT/ddns-update" > "$TMP/ddns-update"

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

# Stubs are shell functions: functions puts /usr/sbin first in PATH, so
# stub programs in PATH would not be used.
#   curl:     prints the next line of $TMP/ips (one line per call), logs args
#   dig:      prints the address in DNS ($TMP/dns, set by the last nsupdate)
#             when asked @SERVER for the FQDN and the record type in use;
#             logs any other query to $T/dig.bad
#   curl:     answers nothing for the hackertarget fallback
#   curl:     a line "!" in $TMP/ips is an HTTP error (curl -f exits 22)
#   ip:       prints $TMP/ifaddr (the interface address)
#   nsupdate: saves its input and arguments, exit code from $TMP/nsupdate.rc;
#             takes $NS_DELAY seconds, notes in $T/overlap a call made
#             while another one runs
#   sleep:    logs its argument, ends the run after $PASSES passes of
#             ddns-update -d
STUBS='
curl() {
	echo "$*" >> "$T/curl.args"
	case "$*" in *hackertarget*) return 0 ;; esac
	n=$(( $(cat "$T/curl.n" 2>/dev/null || echo 0) + 1 )); echo $n > "$T/curl.n"
	[ "$(sed -n "${n}p" "$T/ips")" != "!" ] || return 22
	sed -n "${n}p" "$T/ips" | sed "s/\\\\n/\\
/g"
}
dig() {
	t=A; [ "${USE_IPV6:-}" != true ] || t=AAAA
	case " $* " in
		*" @127.0.0.1 h.test.zone. $t "*) cat "$T/dns" 2>/dev/null ;;
		*) echo "$*" >> "$T/dig.bad" ;;
	esac
}
ip() { cat "$T/ifaddr" 2>/dev/null; }
nsupdate() {
	echo "$*" >> "$T/ns.args"
	[ ! -e "$T/ns.busy" ] || echo overlap >> "$T/overlap"
	: > "$T/ns.busy"
	[ -z "${NS_DELAY:-}" ] || command sleep "$NS_DELAY"
	cat > "$T/ns.in.$(( $(ls "$T"/ns.in.* 2>/dev/null | wc -l) + 1 ))"
	rc=$(cat "$T/nsupdate.rc" 2>/dev/null || echo 0)
	[ "$rc" != 0 ] || sed -n "s/^[[:space:]]*update add [^ ]* [^ ]* [^ ]* //p" "$T"/ns.in.* | tail -1 > "$T/dns"
	rm -f "$T/ns.busy"
	return "$rc"
}
logger() { shift 2; echo "$*" >> "$T/log"; }
chcon() { :; }
sleep() {
	echo "$1" >> "$T/sleep.args"
	p=$(( $(cat "$T/passes" 2>/dev/null || echo 0) + 1 )); echo $p > "$T/passes"
	[ "$p" -lt "$PASSES" ] || exit 0
}
'

# $1 = run dir; the rest are ddns-update arguments
# env -i: configuration variables exported by the caller (IP_LOOKUP_URL,
# CMD, KEY, ...) must not change the paths under test; only USE_IPV6,
# FORCE_TCP and ALLOW_PRIVATE are passed on, because cases set them (the
# caller's values are unset).
unset USE_IPV6 FORCE_TCP ALLOW_PRIVATE
run() {
	d="$1"; shift
	env -i PATH="$PATH" USE_IPV6="${USE_IPV6:-}" FORCE_TCP="${FORCE_TCP:-}" \
	ALLOW_PRIVATE="${ALLOW_PRIVATE:-}" NS_DELAY="${NS_DELAY:-}" \
	T="$d" PASSES="${PASSES:-1}" HOST=h ZONE=test.zone SERVER=127.0.0.1 \
	sh -c "$STUBS"'
		. "$0" "$@"
	' "$TMP/ddns-update" "$@" > "$d/out" 2>&1
	echo $? > "$d/rc"
}

# Each case starts with 192.0.2.250 in DNS.
new_case() { d="$TMP/$1"; mkdir "$d"; printf '%s\n' "$2" > "$d/ips"; echo 192.0.2.250 > "$d/dns"; echo "$d"; }
updates() { cat "$1"/ns.in.* 2>/dev/null | grep -c 'update add' ; }

# H1: a lookup answer with extra lines must not reach nsupdate.
d=$(new_case inject '203.0.113.9\nupdate add www.test.zone. 60 A 198.51.100.66')
run "$d"
check "H1 injected answer: no nsupdate call" "0" "$(ls "$d"/ns.in.* 2>/dev/null | wc -l)"
check "H1 injected answer: run fails" "1" "$( [ "$(cat "$d/rc")" != 0 ] && echo 1 || echo 0)"
check "H1 injected answer: error logged" "1" "$(grep -c 'not a valid A address' "$d/log" 2>/dev/null)"

for bad in '999.1.1.1' '1.2.3' '1.2.3.4 5.6.7.8' '<html>' ''; do
	d=$(new_case "bad$(ls "$TMP" | wc -l)" "$bad")
	run "$d"
	check "H1 rejects '$bad'" "0" "$(ls "$d"/ns.in.* 2>/dev/null | wc -l)"
done

d=$(new_case good '198.51.100.7')
run "$d"
check "H1 valid IPv4 is sent" "1" "$(grep -c 'update add h.test.zone. 600 A 198.51.100.7$' "$d"/ns.in.1 2>/dev/null)"

d=$(new_case good6 '2001:db8::7')
USE_IPV6=true run "$d"
check "H1 valid IPv6 is sent as AAAA" "1" "$(grep -c 'update add h.test.zone. 600 AAAA 2001:db8::7$' "$d"/ns.in.1 2>/dev/null)"

# H2: default lookup URL is HTTPS and curl gets -fsS.
d="$TMP/good"
check "H2 default lookup is https://myexternalip.com/raw" "1" "$(grep -c ' https://myexternalip\.com/raw$' "$d/curl.args")"
check "H2 no plain-http request" "0" "$(grep -c 'http://' "$d/curl.args")"
check "H2 curl uses -fsS" "1" "$(grep -c -- '-fsS .*myexternalip' "$d/curl.args")"

# H2: a failed lookup (curl -f exits 22 on an HTTP error) must not publish
# the interface address instead (a public address passes the private check).
d=$(new_case lookupfail '!')
echo '    inet 198.51.100.5/24 scope global eth0' > "$d/ifaddr"
run "$d"
check "H2 failed lookup: no nsupdate call" "0" "$(ls "$d"/ns.in.* 2>/dev/null | wc -l)"
check "H2 failed lookup: run fails" "1" "$( [ "$(cat "$d/rc")" != 0 ] && echo 1 || echo 0)"

# H2: a failed lookup with no record in DNS (or DNS also unreachable) must
# not end as a silent success: both addresses are empty there.
d=$(new_case lookupfail-nodns '!')
: > "$d/dns"
run "$d"
check "H2 failed lookup, empty DNS: run fails" "1" "$( [ "$(cat "$d/rc")" != 0 ] && echo 1 || echo 0)"
check "H2 failed lookup, empty DNS: error logged" "1" "$(grep -c 'not a valid A address' "$d/log" 2>/dev/null)"

# An unchanged valid address is still a silent no-op.
d=$(new_case unchanged '192.0.2.250')
run "$d"
check "unchanged address: no nsupdate call" "0" "$(ls "$d"/ns.in.* 2>/dev/null | wc -l)"
check "unchanged address: run succeeds" "0" "$(cat "$d/rc")"

# H4: in -d mode the address is looked up again on every pass.
d=$(new_case daemon '198.51.100.1
203.0.113.9')
PASSES=2 run "$d" -d 1
check "H4 -d: two updates" "2" "$(updates "$d")"
check "H4 -d: second pass sends the new address" "1" "$(grep -c 'A 203.0.113.9$' "$d"/ns.in.2 2>/dev/null)"

# H5: a failed nsupdate is logged and -d keeps running.
d=$(new_case failing '198.51.100.1
198.51.100.1')
echo 2 > "$d/nsupdate.rc"
PASSES=2 run "$d" -d 1
check "H5 failure logged" "2" "$(grep -c 'Error: Updating h.test.zone. failed (RC=2)' "$d/log" 2>/dev/null)"
check "H5 -d survives: second pass ran" "2" "$(ls "$d"/ns.in.* 2>/dev/null | wc -l)"

d=$(new_case oneshot '198.51.100.1')
echo 2 > "$d/nsupdate.rc"
run "$d"
check "H5 one-shot: exit status is not 0" "1" "$( [ "$(cat "$d/rc")" != 0 ] && echo 1 || echo 0)"
check "H5 one-shot: failure logged" "1" "$(grep -c 'Error: Updating' "$d/log" 2>/dev/null)"

# M3: special-use addresses are not published (ALLOW_PRIVATE defaults to
# false): CGNAT 100.64/10, loopback 127/8, link-local 169.254/16, 0/8, and
# IPv6 ULA fc00::/7 and link-local fe80::/10. Neighbours outside each range
# are still sent.
sent() { grep -c "update add h.test.zone. 600 $2 $3\$" "$1"/ns.in.1 2>/dev/null; }
rejected() { echo "$(ls "$1"/ns.in.* 2>/dev/null | wc -l)|$(grep -c 'Private IP address update not allowed' "$1/log" 2>/dev/null)"; }
for a in 100.64.3.4 100.127.255.254 127.0.0.1 169.254.1.1 0.1.2.3; do
	d=$(new_case "m3_$a" "$a"); run "$d"
	check "M3 rejects $a" "0|1" "$(rejected "$d")"
done
for a in 100.63.255.255 100.128.0.1 169.253.1.1; do
	d=$(new_case "m3_$a" "$a"); run "$d"
	check "M3 still sends $a" "1" "$(sent "$d" A "$a")"
done
for a in fd00::1 fc00::1 fe80::1 FE80::1 febf::1; do
	d=$(new_case "m3_$a" "$a"); USE_IPV6=true run "$d"
	check "M3 rejects $a" "0|1" "$(rejected "$d")"
done
# fe8::1 and fc::1 are 0fe8:: and 00fc::, outside both ranges.
for a in fbff::1 fec0::1 fe8::1 fc::1; do
	d=$(new_case "m3_$a" "$a"); USE_IPV6=true run "$d"
	check "M3 still sends $a" "1" "$(sent "$d" AAAA "$a")"
done
# ALLOW_PRIVATE=true still lets special-use addresses through.
d=$(new_case m3_allow4 100.64.3.4); ALLOW_PRIVATE=true run "$d"
check "M3 ALLOW_PRIVATE=true sends 100.64.3.4" "1" "$(sent "$d" A 100.64.3.4)"
d=$(new_case m3_allow6 fd00::1); ALLOW_PRIVATE=true USE_IPV6=true run "$d"
check "M3 ALLOW_PRIVATE=true sends fd00::1" "1" "$(sent "$d" AAAA fd00::1)"

# Special-use: IPv4 multicast 224/4 and reserved 240/4 (incl. broadcast),
# IPv6 loopback ::1, unspecified :: and IPv4-mapped ::ffff:0:0/96, in any
# spelling (long forms, upper case, dotted IPv4 tail).
for a in 224.0.0.1 239.255.255.255 240.0.0.1 255.255.255.255; do
	d=$(new_case "su_$a" "$a"); run "$d"
	check "special-use rejects $a" "0|1" "$(rejected "$d")"
done
d=$(new_case su_223 223.255.255.255); run "$d"
check "special-use still sends 223.255.255.255" "1" "$(sent "$d" A 223.255.255.255)"
for a in ::1 :: 0:0:0:0:0:0:0:1 0::1 ::0:1 0:0:0:0:0:0:0:0 \
	::ffff:10.0.0.1 ::ffff:198.51.100.1 ::FFFF:0a00:0001 0:0:0:0:0:ffff:c633:6401 \
	FD00:0:0:0:0:0:0:1 FE80:0000::1; do
	d=$(new_case "su_$a" "$a"); USE_IPV6=true run "$d"
	check "special-use rejects $a" "0|1" "$(rejected "$d")"
done
for a in 2001:db8:0:0:0:0:0:1 ::2:1 64:ff9b::c633:6401; do
	d=$(new_case "su_$a" "$a"); USE_IPV6=true run "$d"
	check "special-use still sends $a" "1" "$(sent "$d" AAAA "$a")"
done
# A dotted IPv4 tail with an octet that is not 0-255 cannot be read, so it
# is rejected; a well-formed dotted tail still goes through.
for a in 2001:db8::1.256.3.4 2001:db8::1.2.a.4; do
	d=$(new_case "su_$a" "$a"); USE_IPV6=true run "$d"
	check "special-use rejects unreadable $a" "0|1" "$(rejected "$d")"
done
d=$(new_case su_dotted 64:ff9b::198.51.100.1); USE_IPV6=true run "$d"
check "special-use still sends 64:ff9b::198.51.100.1" "1" "$(sent "$d" AAAA 64:ff9b::198.51.100.1)"

# M4: "false" (a documented value) must not switch an option on.
d=$(new_case m4_v6false '198.51.100.9'); USE_IPV6=false run "$d"
check "M4 USE_IPV6=false sends an A record" "1" "$(sent "$d" A 198.51.100.9)"
d=$(new_case m4_tcpfalse '198.51.100.9'); FORCE_TCP=false run "$d"
check "M4 FORCE_TCP=false: nsupdate ran" "1" "$(grep -c . "$d/ns.args" 2>/dev/null)"
check "M4 FORCE_TCP=false: no -v" "0" "$(grep -c '^-v ' "$d/ns.args" 2>/dev/null)"
d=$(new_case m4_tcptrue '198.51.100.9'); FORCE_TCP=true run "$d"
check "M4 FORCE_TCP=true: -v" "1" "$(grep -c '^-v ' "$d/ns.args" 2>/dev/null)"

# M9: two runs at the same time (hook, service, cron): the second waits
# for the first, then finds the new address in DNS and sends nothing.
d=$(new_case m9 '198.51.100.4'); echo 198.51.100.4 >> "$d/ips"
NS_DELAY=1 run "$d" & NS_DELAY=1 run "$d"; wait
check "M9 parallel runs: no overlapping nsupdate" "0" "$(grep -c . "$d/overlap" 2>/dev/null || echo 0)"
# ns.args is appended to; two racing calls would both write ns.in.1.
check "M9 parallel runs: one nsupdate call" "1" "$(grep -c . "$d/ns.args" 2>/dev/null)"

# M6: the arguments are read before the config is sourced, so -c works,
# and -d takes the next argument as its interval only if it is a number.
echo 'TTL=77' > "$TMP/custom.conf"
d=$(new_case m6_conf '198.51.100.8'); run "$d" -c "$TMP/custom.conf"
check "M6 -c FILE is used" "1" "$(grep -c 'update add h.test.zone. 77 A 198.51.100.8$' "$d"/ns.in.1 2>/dev/null)"
d=$(new_case m6_dconf '198.51.100.8'); run "$d" -d -c "$TMP/custom.conf"
check "M6 -d -c FILE: default interval" "300" "$(cat "$d/sleep.args" 2>/dev/null)"
check "M6 -d -c FILE: FILE is used" "1" "$(grep -c 'update add h.test.zone. 77 A' "$d"/ns.in.1 2>/dev/null)"
d=$(new_case m6_dnum '198.51.100.8'); run "$d" -d 60
check "M6 -d 60: interval 60" "60" "$(cat "$d/sleep.args" 2>/dev/null)"
d=$(new_case m6_dbad '198.51.100.8'); run "$d" -d abc
check "M6 -d abc: run fails" "1" "$(cat "$d/rc")"
check "M6 -d abc: error shown" "1" "$(grep -c 'Unknown parameter abc' "$d/out")"
# -d 0 would run the lookups without a pause.
d=$(new_case m6_dzero '198.51.100.8'); run "$d" -d 0
check "M6 -d 0: run fails" "1" "$(cat "$d/rc")"
check "M6 -d 0: error shown" "1" "$(grep -c 'Unknown parameter 0' "$d/out")"
# INTERVAL=0 in the config would do the same.
echo 'INTERVAL=0' > "$TMP/zero.conf"
d=$(new_case m6_izero '198.51.100.8'); run "$d" -d -c "$TMP/zero.conf"
check "M6 INTERVAL=0 with -d: run fails" "1" "$(cat "$d/rc")"
check "M6 INTERVAL=0 with -d: no pass" "0" "$(updates "$d")"
check "M6 INTERVAL=0 with -d: error shown" "1" "$(grep -c "INTERVAL must be" "$d/out")"
d=$(new_case m6_cempty '198.51.100.8'); run "$d" -c ""
check "M6 -c empty name: run fails" "1" "$(cat "$d/rc")"
check "M6 -c empty name: no update" "0" "$(updates "$d")"
d=$(new_case m6_missing '198.51.100.8'); run "$d" -c "$TMP/missing.conf"
check "M6 -c missing file: run fails" "1" "$(cat "$d/rc")"
check "M6 -c missing file: no update" "0" "$(updates "$d")"

# The interface address (EXTERNAL=false) is the stable IPv6 address, not a
# temporary (privacy) or deprecated one that soon changes or expires.
echo 'EXTERNAL=false' > "$TMP/iface.conf"
d=$(new_case iface6 '')
printf '%s\n' '    inet6 2001:db8::aaaa/64 scope global temporary dynamic' \
	'    inet6 2001:db8::bbbb/64 scope global deprecated dynamic' \
	'    inet6 2001:db8::5/64 scope global dynamic mngtmpaddr noprefixroute' > "$d/ifaddr"
USE_IPV6=true run "$d" -c "$TMP/iface.conf"
check "interface IPv6: stable address is sent" "1" "$(sent "$d" AAAA 2001:db8::5)"
# Those are IPv6 flags: an IPv4 address whose label (the interface name)
# starts with "temporary" or "deprecated" is still used.
d=$(new_case iface4label '')
printf '%s\n' '    inet 198.51.100.5/24 brd 198.51.100.255 scope global temporary0' > "$d/ifaddr"
run "$d" -c "$TMP/iface.conf"
check "interface IPv4 label temporary0: address is sent" "1" "$(sent "$d" A 198.51.100.5)"
d=$(new_case iface4dep '')
printf '%s\n' '    inet 198.51.100.6/24 scope global deprecated0' > "$d/ifaddr"
run "$d" -c "$TMP/iface.conf"
check "interface IPv4 label deprecated0: address is sent" "1" "$(sent "$d" A 198.51.100.6)"

# A run directory the caller cannot open (it is 0750 ddns-update) must not
# end the run: the update goes on without the lock. Root opens it anyway,
# so the case cannot run as root.
if [ "$(id -u)" = 0 ]; then
	echo "skip unreadable run dir: root opens it anyway"
else
	chmod 000 "$TMP/run"
	d=$(new_case lockdenied '198.51.100.6'); run "$d"
	chmod 755 "$TMP/run"
	check "unreadable run dir: update is sent" "1" "$(sent "$d" A 198.51.100.6)"
	check "unreadable run dir: run succeeds" "0" "$(cat "$d/rc")"
fi

check "dig was always asked @SERVER for the FQDN and type" "" "$(cat "$TMP"/*/dig.bad 2>/dev/null)"

exit $fail
