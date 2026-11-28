#!/bin/sh
# Checks that the #!/bin/sh scripts run under a POSIX sh (dash), as on
# Debian/Ubuntu/Alpine. On Fedora/EL /bin/sh is bash, which hides bashisms.
# - functions loads its conf file ("source" is not POSIX: dash exits 127),
# - web_query picks the BusyBox wget options for CMD=wget_busybox,
# - the NetworkManager hook runs the update for the configured interface.
# Run from anywhere: sh tests/posix-sh.sh
set -u

if ! command -v dash >/dev/null 2>&1; then
	echo "skip posix-sh checks: dash is not installed"
	exit 0
fi

ROOT=$(cd "$(dirname "$0")/.." && pwd)
TMP=$(mktemp -d) || exit 1
trap 'rm -rf "$TMP"' EXIT
mkdir "$TMP/conf"
# Use copies: functions sources $CONF_DIR/ddns-update.conf, and the hook
# sources /etc/ddns-update/ddns-update.conf and
# /usr/libexec/ddns-update/functions.
sed "s#^CONF_DIR=.*#CONF_DIR=$TMP/conf#" "$ROOT/functions" > "$TMP/functions"
sed -e "s#/usr/libexec/ddns-update/functions#$TMP/hook-functions#" \
	-e "s#/etc/ddns-update/ddns-update.conf#$TMP/hook.conf#" \
	"$ROOT/50-ddns-update" > "$TMP/50-ddns-update"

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

# HOST, ZONE and SERVER are set, so sourcing functions sends no DNS query.
cat > "$TMP/conf/ddns-update.conf" <<'EOF'
HOST=h
ZONE=test.zone
SERVER=127.0.0.1
EOF
check "functions loads its conf under dash" "h test.zone 127.0.0.1 rc=0" \
	"$(env -i PATH="$PATH" dash -c '. "$0"; echo "$HOST $ZONE $SERVER rc=$?"' "$TMP/functions" 2>&1)"
rm "$TMP/conf/ddns-update.conf"

# $1 = CMD; prints the wget arguments web_query uses (USEPROXY=false).
wget_args() {
	env -i PATH="$PATH" CMD="$1" USEPROXY=false HOST=h ZONE=test.zone \
		SERVER=127.0.0.1 dash -c '
		wget() { echo "$*"; }
		. "$0"
		web_query https://ip.test/
	' "$TMP/functions" 2>&1
}
check "web_query CMD=wget_busybox under dash" "--proxy off -T 15 -q -O - https://ip.test/" \
	"$(wget_args wget_busybox)"
check "web_query CMD=wget under dash" "--no-proxy -T 15 -q -O - https://ip.test/" \
	"$(wget_args wget)"

# The hook's config sets the interface; its functions stub records the run.
echo IF=eth0 > "$TMP/hook.conf"
cat > "$TMP/hook-functions" <<'EOF'
logger() { :; }
discover_update() { echo "update $IF"; }
EOF
check "hook updates for the configured interface under dash" "update eth0" \
	"$(env -i PATH="$PATH" dash -e "$TMP/50-ddns-update" eth0 up 2>&1)"
check "hook ignores another interface under dash" "" \
	"$(env -i PATH="$PATH" dash -e "$TMP/50-ddns-update" wlan0 up 2>&1)"

exit $fail
