#!/bin/sh
# Checks ddns-dbus-daemon and its systemd unit (audit M10, M11, L9):
# - only signals from NetworkManager are watched (no sender match let any
#   local user trigger runs),
# - a burst of signals gives one run, not one run per signal,
# - when dbus-monitor ends (missing, system bus restart) the daemon fails,
#   so systemd restarts it, and its stderr is kept.
# dbus-monitor and ddns-update are stub programs in PATH (the daemon does
# not change PATH). Takes about 16 seconds.
# Run from anywhere: sh tests/dbus-daemon.sh
set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd)
TMP=$(mktemp -d) || exit 1
trap 'rm -rf "$TMP"' EXIT
mkdir "$TMP/bin"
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

if ! command -v bash >/dev/null 2>&1; then
	echo "skip dbus-daemon checks: bash is not installed"
	exit 0
fi

# dbus-monitor stub: logs its arguments, prints the --profile header and a
# burst of 8 signals, then one more signal 3 seconds later, then ends.
cat > "$TMP/bin/dbus-monitor" <<'EOF'
#!/bin/sh
printf '%s\n' "$@" > "$T/monitor.args"
[ "$MODE" = fail ] && { echo "dbus-monitor: cannot connect" >&2; exit 1; }
echo "#type timestamp serial sender destination path interface member"
# storm: a signal every second for 12 seconds, then the end.
if [ "$MODE" = storm ]; then
	for i in 1 2 3 4 5 6 7 8 9 10 11 12; do sleep 1; echo "sig $i.0 1 :1.5 (null) /org/freedesktop/NetworkManager/IP4Config/1"; done
	exit 0
fi
for i in 1 2 3 4 5 6 7 8; do echo "sig 1.$i 1 :1.5 (null) /org/freedesktop/NetworkManager/IP4Config/$i"; done
sleep 3
echo "sig 4.0 1 :1.5 (null) /org/freedesktop/NetworkManager/IP4Config/9"
EOF
printf '#!/bin/sh\necho run >> "$T/runs"\n' > "$TMP/bin/ddns-update"
chmod +x "$TMP/bin/"*

# $1 = MODE (ok or fail); prints the exit code.
daemon() {
	rm -f "$TMP/runs"
	env -i PATH="$TMP/bin:$PATH" T="$TMP" MODE="$1" bash "$ROOT/ddns-dbus-daemon" > /dev/null 2> "$TMP/err"
	echo $?
}

rc=$(daemon ok)
check "M10 burst + later signal: two runs" "2" "$(grep -c . "$TMP/runs" 2>/dev/null)"
check "M10 only NetworkManager's signals" "1" "$(grep -c "sender='org.freedesktop.NetworkManager'" "$TMP/monitor.args")"
check "M11 dbus-monitor ended: daemon fails" "1" "$rc"
check "M11 dbus-monitor ended: reason on stderr" "1" "$(grep -c 'dbus-monitor ended' "$TMP/err")"
rc=$(daemon fail)
check "M11 dbus-monitor fails: daemon fails" "1" "$rc"
check "M11 dbus-monitor fails: its error is kept" "1" "$(grep -c 'cannot connect' "$TMP/err")"
check "M11 dbus-monitor fails: no run" "" "$(cat "$TMP/runs" 2>/dev/null)"

# Signals that never stop for 2 seconds (a flapping link) must not hold
# the update back for good: the drain ends after 10 seconds.
rc=$(daemon storm)
check "signal storm: a run during the storm and one after it" "2" "$(grep -c . "$TMP/runs" 2>/dev/null)"

# The unit restarts the daemon and waits for the network (M11, L9).
U="$ROOT/ddns-update.service"
for line in Restart=always Wants=network-online.target NoNewPrivileges=yes \
	ProtectSystem=strict ProtectHome=yes PrivateTmp=yes; do
	check "unit: $line" "1" "$(grep -c "^$line$" "$U")"
done
check "unit: After=network-online.target" "1" "$(grep -c '^After=.*network-online.target' "$U")"
check "unit: no syslog.target" "0" "$(grep -c 'syslog.target' "$U")"
check "unit: no PIDFile" "0" "$(grep -c '^PIDFile=' "$U")"

exit $fail
