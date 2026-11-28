#!/bin/sh
# Checks the SysV init script ddns-update.initscript (EL6 builds, audit L7):
# - start returns (the daemon never forks; daemon() waited for it) and
#   records the PID, so status and stop find the daemon,
# - stop ends the whole daemon (its pipeline and dbus-monitor too),
# - start fails with a message when networking is not up.
# The init functions, runuser and the daemon are stubs; nothing runs as
# another user. Run from anywhere: sh tests/initscript.sh
set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd)
TMP=$(mktemp -d) || exit 1
# End any stub daemon process that is left (they all run from $TMP).
trap 'pkill -f "$TMP/ddns-dbus-daemon" 2>/dev/null; rm -rf "$TMP"' EXIT
mkdir "$TMP/bin" "$TMP/lock" "$TMP/run"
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

for c in bash setsid pgrep; do
	if ! command -v $c >/dev/null 2>&1; then
		echo "skip initscript checks: $c is not installed"
		exit 0
	fi
done

sed -e "s#^\. /etc/rc.d/init.d/functions#. $TMP/rc-functions#" \
	-e "s#/var/lock/subsys#$TMP/lock#g" -e "s#/var/run#$TMP/run#g" \
	-e "s#^exec=.*#exec=$TMP/ddns-dbus-daemon#" \
	"$ROOT/ddns-update.initscript" > "$TMP/initscript"
# The daemon stub stays in the foreground with a pipeline, as the real one.
# Its child is a script in $TMP, so pgrep finds only this test's processes.
printf '#!/bin/sh\n"$0.child" | cat\n' > "$TMP/ddns-dbus-daemon"
printf '#!/bin/sh\nsleep 300\n' > "$TMP/ddns-dbus-daemon.child"
# runuser -s SHELL USER -c COMMAND: run COMMAND as the current user.
printf '#!/bin/sh\nshift 3\nexec /bin/sh -c "$2"\n' > "$TMP/bin/runuser"
chmod +x "$TMP/ddns-dbus-daemon" "$TMP/ddns-dbus-daemon.child" "$TMP/bin/runuser"
# Init functions as in EL6, reduced to what the script uses.
cat > "$TMP/rc-functions" <<'EOF'
success() { :; }
failure() { :; }
# status -p PIDFILE NAME
status() { [ -s "$2" ] && kill -0 "$(cat "$2")" 2>/dev/null; }
# killproc -p PIDFILE NAME
killproc() { kill "$(cat "$2")" 2>/dev/null; r=$?; rm -f "$2"; return $r; }
# daemon [--user=U] [--pidfile=F] COMMAND: runs COMMAND in the foreground.
daemon() { shift 2; "$@"; }
EOF

# $1 = action; prints the exit code (start must not hang).
init() {
	PATH="$TMP/bin:$PATH" timeout 5 bash "$TMP/initscript" "$1" > "$TMP/out" 2>&1
	echo $?
}
pid() { cat "$TMP/run/ddns-dbus-daemon.pid" 2>/dev/null; }
# A zombie (ended, not yet reaped) does not count.
alive() { [ -n "$1" ] && kill -0 "$1" 2>/dev/null && [ "$(sed 's/.*) //;s/ .*//' /proc/$1/stat 2>/dev/null)" != Z ] && echo yes || echo no; }

check "L7 networking down: start fails" "1" "$(init start)"
check "L7 networking down: says why" "1" "$(grep -c 'networking is not up' "$TMP/out")"

touch "$TMP/lock/network"
check "L7 start returns 0" "0" "$(init start)"
p=$(pid)
check "L7 start records a running PID" "yes" "$(alive "$p")"
check "L7 status: running" "0" "$(init status)"
check "L7 start again: still one daemon" "0|$p" "$(init start)|$(pid)"
check "L7 stop returns 0" "0" "$(init stop)"
sleep 1
check "L7 stop: daemon ended" "no" "$(alive "$p")"
check "L7 stop: its pipeline ended" "0" "$(pgrep -fc "$TMP/ddns-dbus-daemon.child")"
check "L7 status: stopped" "1" "$( [ "$(init status)" != 0 ] && echo 1 || echo 0)"

# A stale PID file (the daemon died) whose PID now leads another process
# group: stop must not end that group.
setsid sleep 300 & other=$!
sleep 1
echo "$other" > "$TMP/run/ddns-dbus-daemon.pid"
# The daemon is stopped already: that is success (LSB).
check "stale PID file: stop returns 0" "0" "$(init stop)"
check "stale PID file: stop leaves another process group alone" "yes" "$(alive "$other")"
check "stale PID file: stop removes it" "" "$(pid)"
kill "$other" 2>/dev/null
check "not running: stop returns 0" "0" "$(init stop)"

# A daemon that ends at once (no system bus): start fails and leaves no
# PID or lock file.
mv "$TMP/ddns-dbus-daemon" "$TMP/daemon.good"
printf '#!/bin/sh\nexit 1\n' > "$TMP/ddns-dbus-daemon"; chmod +x "$TMP/ddns-dbus-daemon"
check "daemon ends at once: start fails" "1" "$(init start)"
check "daemon ends at once: no PID or lock file" "|no" "$(pid)|$([ -e "$TMP/lock/ddns-dbus-daemon" ] && echo yes || echo no)"
mv "$TMP/daemon.good" "$TMP/ddns-dbus-daemon"

# NetworkManager alone (no network service) is enough.
rm "$TMP/lock/network"; touch "$TMP/lock/NetworkManager"
check "L7 NetworkManager only: start returns 0" "0" "$(init start)"
check "L7 NetworkManager only: stop returns 0" "0" "$(init stop)"

exit $fail
