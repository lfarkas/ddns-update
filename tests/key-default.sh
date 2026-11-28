#!/bin/sh
# Checks which key file set_defaults in ./functions picks for KEY.
# Run from anywhere: sh tests/key-default.sh
set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
CONF_DIR="$TMP/conf"
mkdir "$CONF_DIR"
# functions hard-codes CONF_DIR=/etc/ddns-update; point it at the temp dir.
sed "s#^CONF_DIR=.*#CONF_DIR=$CONF_DIR#" "$ROOT/functions" > "$TMP/functions"

fail=0

# $1 = case name, $2 = expected KEY, $3 = KEY given by the user (may be empty)
check() {
	# SERVER is set so set_defaults does not query DNS.
	# env -i: the caller's environment (CONF, ...) cannot change the result.
	got=$(env -i PATH="$PATH" KEY="$3" HOST=h ZONE=test.zone SERVER=127.0.0.1 \
		sh -c '. "$1" && printf %s "$KEY"' sh "$TMP/functions")
	if [ "$got" = "$2" ]; then
		echo "ok   $1"
	else
		echo "FAIL $1: expected '$2', got '$got'"
		fail=1
	fi
}

LEGACY="$CONF_DIR/Ktest.zone.*.private"
NEW="$CONF_DIR/test.zone.key"

check "no key file -> legacy pattern" "$LEGACY" ""

touch "$CONF_DIR/Ktest.zone.+165+00001.private"
check "legacy K* only -> legacy pattern" "$LEGACY" ""

touch "$NEW"
check "both -> tsig-keygen file" "$NEW" ""

check "explicit KEY wins" "/x/custom.key" "/x/custom.key"

exit $fail
