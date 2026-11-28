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
		# L8: no stray directory; the package owns its libexec directory.
		check "rpm: owns /usr/libexec/ddns-update" "drwxr-xr-x root root" "$(attrs /usr/libexec/ddns-update)"
		# The programs the scripts run are required (audit M11).
		rpm -qp --nosignature --requires "$RPM" > "$TMP/requires" 2>&1
		for r in bind-utils curl iproute util-linux; do
			check "rpm requires $r" "1" "$(grep -c "^$r\( \|$\)" "$TMP/requires")"
		done
		check "rpm requires dbus-monitor's package" "1" "$(grep -c '^dbus-tools\( \|$\)\|^dbus\( \|$\)' "$TMP/requires")"
		# The log file is a file the service user can write (audit M7).
		# Only root and the service user may open (and so flock) the run lock.
		check "rpm: /run/ddns-update" "drwxr-x--- ddns-update ddns-update" "$(attrs /run/ddns-update)"
		check "rpm: /var/log/ddns-update.log" "-rw-r----- ddns-update ddns-update" "$(attrs /var/log/ddns-update.log)"
		# An upgrade keeps an edited conf (noreplace) and the key files with
		# their old owner; %post must give the ones the user owns to root.
		# Run the %post loop on a temp dir, with stat/chown/chmod stubbed.
		rpm -qp --nosignature --qf '%{POSTIN}' "$RPM" > "$TMP/post" 2>&1
		mkdir -p "$TMP/etc" "$TMP/bin"
		sed -n '\|^for f in /etc/ddns-update/\*; do$|,/^done$/p' "$TMP/post" |
			sed "s|/etc/ddns-update/|$TMP/etc/|" > "$TMP/post-loop"
		: > "$TMP/etc/ddns-update.conf"; : > "$TMP/etc/my.zone.key"
		: > "$TMP/etc/root.key"; mkdir "$TMP/etc/sub"
		ln -s "$TMP/etc/my.zone.key" "$TMP/etc/link.key"
		# stat stub: root.key belongs to root, everything else to ddns-update.
		printf '#!/bin/sh\ncase "$3" in */root.key) echo root;; *) echo ddns-update;; esac\n' > "$TMP/bin/stat"
		printf '#!/bin/sh\necho "$(basename "$0") $1 ${2##*/}" >> "%s"\n' "$TMP/calls" > "$TMP/bin/chown"
		cp "$TMP/bin/chown" "$TMP/bin/chmod"; chmod +x "$TMP/bin/"*
		PATH="$TMP/bin:$PATH" sh "$TMP/post-loop" > /dev/null 2>&1
		check "rpm %post: gives user-owned files to root" \
			"chown root:ddns-update ddns-update.conf|chmod 640 ddns-update.conf|chown root:ddns-update my.zone.key|chmod 640 my.zone.key" \
			"$(sort -k3,3 -s "$TMP/calls" 2>/dev/null | paste -sd'|')"
	else
		echo "FAIL rpmbuild failed:"
		tail -5 "$TMP/rpmbuild.log"
		fail=1
	fi
else
	echo "skip rpm checks: rpmbuild is not installed"
fi

check "tmpfiles: run lock directory is 0750" "1" "$(grep -c '^d /run/ddns-update 0750 ddns-update ddns-update' "$ROOT/tmpfiles-ddns-update.conf")"

# L8: spec tags and sections.
S="$ROOT/ddns-update.spec"
check "spec: Source0 is the GitHub archive" "1" "$(grep -c '^Source0: *https://github.com/lfarkas/%{name}/archive/%{version}/%{name}-%{version}.tar.gz$' "$S")"
check "spec: no stray lfarkas directory" "0" "$(grep -c '%{name}/lfarkas' "$S")"
check "spec: no BuildRoot" "0" "$(grep -c '^BuildRoot:' "$S")"
check "spec: no %clean" "0" "$(grep -c '^%clean' "$S")"
check "spec: Group only for EL6 and older" "%if 0%{?rhel} && 0%{?rhel} <= 6" "$(grep -B1 '^Group:' "$S" | head -1)"
check "spec: %check runs the tests" "1" "$(grep -c '^%check$' "$S")"
check "Makefile: test target" "1" "$(grep -c '^test:' "$ROOT/Makefile" 2>/dev/null)"
# The newest %changelog entry is for the spec's Version, release 1.
SPEC_VER=$(sed -n 's/^Version:[[:space:]]*//p' "$S")
check "spec: newest changelog entry is $SPEC_VER-1" "$SPEC_VER-1" "$(sed -n '/^%changelog$/,$ { s/^\* .* - \([^ ]*\)$/\1/p; }' "$S" | head -1)"

# Key-file hints: owner root:ddns-update, mode 640; never owned by the user.
for f in README ddns-update.conf; do
	check "$f: no 'chown ddns-update:' hint" "0" "$(grep -c 'chown ddns-update:' "$ROOT/$f")"
	check "$f: 'chown root:ddns-update' hint" "1" "$( [ "$(grep -c 'chown root:ddns-update' "$ROOT/$f")" -ge 1 ] && echo 1 || echo 0)"
	check "$f: 'chmod 640' hint" "1" "$( [ "$(grep -c 'chmod 640' "$ROOT/$f")" -ge 1 ] && echo 1 || echo 0)"
done
# chmod 640 on a glob would also hit a subdirectory (e.g. keys/) and drop
# its x bit, so the service could no longer reach a key in it.
check "README: no 'chmod 640 /etc/ddns-update/*' hint" "0" "$(grep -c 'chmod 640 /etc/ddns-update/\*' "$ROOT/README")"
# M12: the manual install puts functions and the hook where the scripts
# look for them; ddns-update itself is not the hook (it rejects the
# hook's arguments).
check "README: installs functions" "1" "$(grep -c 'functions /usr/libexec/ddns-update/functions' "$ROOT/README")"
check "README: installs 50-ddns-update as the hook" "1" "$(grep -c '50-ddns-update /etc/NetworkManager/dispatcher.d/50-ddns-update' "$ROOT/README")"
check "README: ddns-update is not linked as the hook" "0" "$(grep -c 'ln .*/usr/bin/ddns-update /etc/NetworkManager' "$ROOT/README")"
# L10: no docs drift.
check "README: no docker image (no Dockerfile here)" "0" "$(grep -c 'docker run' "$ROOT/README")"
check "README: unit and init script are not in sample/" "0" "$(grep -c 'from the sample directory' "$ROOT/README")"
check "README: cron text matches the 5-minute sample" "0" "$(grep -c 'once a month\|twice a month' "$ROOT/README")"
check "conf: IF explains the hook" "1" "$(grep -c 'NetworkManager hook' "$ROOT/ddns-update.conf")"

# A manual install has no package to create the group the chown names.
check "README: 'groupadd -r ddns-update' hint" "1" "$(grep -c 'groupadd -r ddns-update' "$ROOT/README")"
# ... and it must come before the first chown that names the group.
first() { grep -n "$1" "$ROOT/README" | head -1 | cut -d: -f1; }
check "README: groupadd before chown root:ddns-update" "1" "$( [ "$(first 'groupadd -r ddns-update')" -lt "$(first 'chown root:ddns-update')" ] 2>/dev/null && echo 1 || echo 0)"

exit $fail
