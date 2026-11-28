#!/bin/sh
# Checks the ownership of the config directory and file (audit H3):
# /etc/ddns-update must be root:ddns-update 0750 and ddns-update.conf
# root:ddns-update 0640, so the ddns-update user can read but not change
# what root sources (NetworkManager dispatcher, cron). Builds the RPM in a
# temp dir (nothing is installed) and reads the modes rpm records. Also
# checks that the README and conf hints give key files the same owner.
# Run from anywhere: sh tests/packaging.sh
set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd)
TMP=$(mktemp -d) || exit 1
trap 'rm -rf "$TMP"' EXIT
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

# The RPM part needs rpmbuild; say so instead of passing silently.
if command -v rpmbuild >/dev/null 2>&1; then
	VER=$(sed -n 's/^Version:[[:space:]]*//p' "$ROOT/ddns-update.spec")
	mkdir -p "$TMP/rpm/SOURCES" "$TMP/src/ddns-update-$VER"
	# Package the working tree as it is, without .git or local tool state.
	(cd "$ROOT" && tar --exclude=.git --exclude=.claude -cf - .) |
		(cd "$TMP/src/ddns-update-$VER" && tar -xf -)
	tar -C "$TMP/src" -czf "$TMP/rpm/SOURCES/ddns-update-$VER.tar.gz" "ddns-update-$VER"
	if rpmbuild -bb --nodeps --define "_topdir $TMP/rpm" "$ROOT/ddns-update.spec" \
		> "$TMP/rpmbuild.log" 2>&1; then
		RPM=$(find "$TMP/rpm/RPMS" -name 'ddns-update-*.rpm' | head -1)
		# rpm -qlv cuts user names to 8 characters; print them in full.
		rpm -qp --nosignature \
			--qf '[%{FILEMODES:perms} %{FILEUSERNAME} %{FILEGROUPNAME} %{FILENAMES}\n]' \
			"$RPM" > "$TMP/files" 2>&1
		attrs() { awk -v p="$1" '$4 == p { print $1, $2, $3 }' "$TMP/files"; }
		check "rpm: /etc/ddns-update" "drwxr-x--- root ddns-update" "$(attrs /etc/ddns-update)"
		check "rpm: /etc/ddns-update/ddns-update.conf" "-rw-r----- root ddns-update" "$(attrs /etc/ddns-update/ddns-update.conf)"
		# An upgrade keeps an edited conf (noreplace) with its old owner and
		# mode; %post must give it to root.
		rpm -qp --nosignature --qf '%{POSTIN}' "$RPM" > "$TMP/post" 2>&1
		check "rpm %post: chown kept conf to root" "1" "$(grep -c 'chown root:ddns-update "$conf" && chmod 640 "$conf"' "$TMP/post")"
		check "rpm %post: conf path" "1" "$(grep -cx 'conf=/etc/ddns-update/ddns-update.conf' "$TMP/post")"
	else
		echo "FAIL rpmbuild failed:"
		tail -5 "$TMP/rpmbuild.log"
		fail=1
	fi
else
	echo "skip rpm checks: rpmbuild is not installed"
fi

# Key-file hints: owner root:ddns-update, mode 640; never owned by the user.
for f in README ddns-update.conf; do
	check "$f: no 'chown ddns-update:' hint" "0" "$(grep -c 'chown ddns-update:' "$ROOT/$f")"
	check "$f: 'chown root:ddns-update' hint" "1" "$( [ "$(grep -c 'chown root:ddns-update' "$ROOT/$f")" -ge 1 ] && echo 1 || echo 0)"
	check "$f: 'chmod 640' hint" "1" "$( [ "$(grep -c 'chmod 640' "$ROOT/$f")" -ge 1 ] && echo 1 || echo 0)"
done
# A manual install has no package to create the group the chown names.
check "README: 'groupadd -r ddns-update' hint" "1" "$(grep -c 'groupadd -r ddns-update' "$ROOT/README")"

exit $fail
