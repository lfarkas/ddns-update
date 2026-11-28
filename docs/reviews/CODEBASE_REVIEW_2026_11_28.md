# Codebase review — ddns-update — 2026-11-28

| | |
|---|---|
| Audited ref | `origin/master` |
| Audited SHA | `52e3926d3cf781bb0166e1170c600f2e4c11f14b` |
| Date | 2026-11-28 |
| Mode | full |
| Prior review | none (first report in `docs/reviews/`) |
| Resolution | H1, H2, H4, H5 and M2 fixed in PR #6 (merged as `70eb8b4`); H3 fixed in PR #7 (merged as `b8dd0a6`); M3 and M4 fixed in PR #8 (merged as `2009642`); M1, M5–M12 and L1–L11 fixed in PR #10 (merged as `ae7e298`); none are open |

## Executive summary

| Severity | Count |
|---|---|
| Critical | 0 |
| High | 5 |
| Medium | 12 |
| Low | 11 |

The most serious problem is a chain of two High findings (H1 + H2).
- The external IP comes from a **plain-HTTP** lookup by default.
- It goes into the TSIG-signed `nsupdate` input **without any check**.

So an attacker on the network path can inject extra `update` commands. The key signs them. When `allow-update { key … }` covers the whole zone (as it does on oracle-arm3 for `dynamic.lfarkas.org` and `client.lenux.hu`), the attacker can rewrite any record in the zone.

Other High findings:
- The config owned by the service user is run as **root** (H3).
- The `-d` daemon keeps sending its first IP (H4).
- `set -e` hides every update failure and stops the daemon (H5).

## Coverage

**SAST** (`$AUDIT_OUT/sast-status.txt`):

```
shellcheck 0.11.0 (whole repo, shell scripts): RAN 116 findings / 10 files (error 4, warning 34, info 60, style 18); per-file reruns exited 0/1 (no crash), stderr empty
gosec / ESLint / npm audit / bandit / cargo clippy: N/A: no go.mod, package.json, pyproject.toml/setup.py or Cargo.toml in the repo (POSIX/bash shell project)
```

The project is plain POSIX/bash shell, with no Go, JS, Python or Rust project. So none of the standard tools apply. shellcheck is the only analyzer that fits, and it ran on all 10 shell files. Each file was also re-run on its own to show it did not crash.

**Review agents** (read-only, run in parallel):

| Agent | Coverage | Not reviewed |
|---|---|---|
| Security | 16 of 16 files | none |
| Code quality | 15 of 17 files (README in part) | renovate.json, .gitignore |
| Concurrency & process lifecycle | 17 of 17 files | none |
| Packaging, files & storage | 14 of 16 files (+ LICENSE header) | tests/key-default.sh, tests/dig-comments.sh |

Side effect during the audit: the packaging agent's first sandbox run was not fully stubbed (`functions` puts `/usr/sbin` first in `PATH`). It made one real DNS lookup of the reserved name `ns.example.com` through the local resolver and wrote one test line to the local syslog. No DNS update was sent. All its findings come from a fully stubbed rerun.

## New findings

| ID | Sev | Location | Description | Status |
|---|---|---|---|---|
| H1 | High | functions:129, 138-144 | Unvalidated `NEW_IP` is put into the nsupdate input; a newline injects extra signed `update` commands | Fixed (PR #6) |
| H2 | High | functions:43, ddns-update.conf:91-98 | Default external-IP lookup (and every documented alternative) uses plain HTTP | Fixed (PR #6) |
| H3 | High | ddns-update.spec:131-132, 50-ddns-update:9, functions:10, functions:136 | Config dir and file are owned by the `ddns-update` service user, but root sources them (dispatcher, cron); root also runs `chcon` on a `KEY` path the user controls | Fixed (PR #7) |
| H4 | High | functions:128, ddns-update:29-32 | `-d` daemon finds `NEW_IP` once and never again, so it reverts correct updates made by other runs | Fixed (PR #6) |
| H5 | High | functions:3, 164-172, 147, 157 | Under `set -e` a failed `nsupdate` exits right away: the error log never runs and the `-d` daemon dies | Fixed (PR #6) |
| M1 | Medium | functions:63-64 [SAST] | `USEPROXY=false` does not disable the proxy (`'*'` passed to curl with literal quotes) | Fixed (PR #10) |
| M2 | Medium | functions:129, 64 | A failed external lookup silently falls back to the interface IP; `curl -s` without `-f` accepts an HTTP error page as the IP | Fixed (PR #6) |
| M3 | Medium | functions:155 | Private-range filter covers only RFC1918: CGNAT 100.64/10, 127/8, 169.254/16, 0/8 and all IPv6 pass | Fixed (PR #8) |
| M4 | Medium | functions:34-35 | `USE_IPV6=false` / `FORCE_TCP=false` (documented values) *enable* the option | Fixed (PR #8) |
| M5 | Medium | functions:106, 119 | IPv6 mode is broken: the current record is always looked up as A, and `get_interface_ip` cannot parse IPv6 | Fixed (PR #10) |
| M6 | Medium | ddns-update:9-18 | `-c FILE` is ignored (the default conf is already sourced); `-d -c X` takes `-c` as INTERVAL | Fixed (PR #10) |
| M7 | Medium | functions:46, 51; ddns-update.spec:136 | Setting `LOGFILE` either stops every update (`logger -f` on a missing file returns 1 under `set -e`) or is ignored; `%ghost %dir` declares the log file as a directory | Fixed (PR #10) |
| M8 | Medium | 50-ddns-update:9, 14; functions:15 | With the shipped config (`IF=` → eth0) the NetworkManager hook never updates on hosts with modern interface names; it still runs DNS lookups on every event, with no timeouts | Fixed (PR #10) |
| M9 | Medium | 50-ddns-update, ddns-dbus-daemon, sample cron, `-d` | No lock between the callers: concurrent runs can leave a stale IP in DNS | Fixed (PR #10) |
| M10 | Medium | ddns-dbus-daemon:7-11 | One full run per D-Bus signal (no coalescing, all IP4Config objects); no `sender=` match, so any local user can trigger runs | Fixed (PR #10) |
| M11 | Medium | ddns-update.service, ddns-update.spec:13 | Service ends silently when dbus-monitor exits or is missing; no `Restart=`; dbus-tools/curl/iproute not required | Fixed (PR #10) |
| M12 | Medium | README:12-14 | Manual install is wrong: linking `/usr/bin/ddns-update` as the dispatcher fails ("Unknown parameter eth0"), and `functions` is never copied | Fixed (PR #10) |
| L1 | Low | functions:135 | Several legacy `K*.private` files (after a rollover) give "Key file missing" because the glob is unquoted | Fixed (PR #10) |
| L2 | Low | functions:22-23 | Hostname with no dot gives ZONE=hostname and FQDN `host.host.` | Fixed (PR #10) |
| L3 | Low | functions:50, 129, 153 | Boolean settings are run as commands (`ALLOW_PRIVATE=yes` runs `yes` forever) | Fixed (PR #10) |
| L4 | Low | functions:10, 50-ddns-update:14 [SAST] | bash-only `source` and `==` under `#!/bin/sh` (break on dash; fine on Fedora/EL) | Fixed (PR #10) |
| L5 | Low | ddns-update:28, ddns-update.service:8, tmpfiles-ddns-update.conf | PID file handling: `PIDFile=` is never written; root writes the pid into a directory the user owns; no cleanup trap | Fixed (PR #10) |
| L6 | Low | functions:91-96, 111-112 | SOA and current-record lookups are not authenticated; the web fallback sends the FQDN to a third party | Fixed (PR #10) |
| L7 | Low | ddns-update.initscript:33, 36, 46 | SysV script (EL≤6 builds only): `start` hangs or silently does nothing; `stop`/`status` cannot find the daemon | Fixed (PR #10) |
| L8 | Low | ddns-update.spec | License tag `GPLv2+` vs GPLv3 LICENSE (and not SPDX); Source0 URL; stray `mkdir …/lfarkas`; unowned dirs; obsolete sections; stale changelog | Fixed (PR #10) |
| L9 | Low | ddns-update.service | Obsolete `After=syslog.target`; `network.target` instead of network-online; no hardening | Fixed (PR #10) |
| L10 | Low | README:3-7, 65-66, 99-104; ddns-update.conf:53 | Docs drift: Dockerfile is git-ignored, wrong "sample" paths and cron frequency; the key comment lacks the chown hint | Fixed (PR #10) |
| L11 | Low | tests/ | Tests can be affected by the caller's environment (an exported `SERVER`), the dig stub ignores its arguments, the core update path is untested, and nothing runs the tests automatically | Fixed (PR #10) |

## Detailed analysis

### H1 — nsupdate command injection through `NEW_IP`

```sh
# functions:129
$EXTERNAL && NEW_IP="`get_external_ip`" || NEW_IP="`get_interface_ip`"
# functions:138-144
nsupdate $TCP -k $KEY <<-EOF
	server $SERVER
	zone $ZONE
	update delete $FQDN $RRTYPE
	update add $FQDN $TTL $RRTYPE $NEW_IP
	send
EOF
```

**Scenario:**
1. The lookup returns `203.0.113.9\nupdate add www.<zone>. 60 A 198.51.100.66\nupdate delete <zone>. MX`.
2. The heredoc expands this into three update lines. All are signed with the TSIG key.
3. The run logs "DNS Update was succesful". The security agent reproduced this with stubbed `curl` and `nsupdate`.
4. The private-IP `case` (functions:155) matches the whole string against `10.*` and similar patterns, so a public first line passes it.
5. The same text also writes fake lines into the log (functions:137).

**Fix:** accept `NEW_IP` only if it is a single line and a valid address for `RRTYPE`. Use `case` with a character set and length check, then check the format strictly. Reject `HOST`, `ZONE`, `SERVER`, `TTL` and `FQDN` if they contain whitespace or newlines, before the heredoc runs.

### H2 — External-IP lookup over plain HTTP

`functions:43` uses `IP_LOOKUP_URL="http://myexternalip.com/raw"`, and every alternative listed in `ddns-update.conf` is also `http://`.

**Scenario:** an attacker on public Wi-Fi or at the ISP (or a future owner of the domain) answers the request. The client then signs and publishes the attacker's IP for its FQDN. Together with H1, this becomes a rewrite of the whole zone.

**Fix:** use an HTTPS default (for example `https://ifconfig.me/ip` or a self-hosted endpoint), `curl -fsS --proto =https --max-time 10`, and the H1 checks. Treat an empty or non-2xx response as an error.

### H3 — The service user owns code that root runs

```
# ddns-update.spec:131-132
%attr(700,%{name},%{name}) %dir %{_sysconfdir}/%{name}
%attr(644,%{name},%{name}) %config(noreplace) %{_sysconfdir}/%{name}/%{name}.conf
```

- The NetworkManager dispatcher (`50-ddns-update`, runs as root) and the sample cron job (root) both `source` this file through `functions:10`.
- Anything that runs as `ddns-update` (the systemd daemon's user) can add a shell command to the conf. Root then runs it on the next link-up or within 5 minutes.
- That user can also set `KEY`, or replace `$ZONE.key`, with a path such as `/etc/shadow`. Root then runs `chcon -t dnssec_t` on it (functions:136), which relabels the file.

**Fix:**
- Directory `root:ddns-update 0750`.
- Config `root:ddns-update 0640`.
- Key files `root:ddns-update 0640`.
- Update the README and conf comments (they currently say `chown ddns-update:`).
- Do not `chcon` a path that someone other than root controls.

### H4 — The `-d` daemon keeps re-publishing a stale IP

`discover_ip` (functions:128) looks up the IP only `if [ -z "$NEW_IP" ]`. The `-d` loop (ddns-update:29-32) never clears it.

**Scenario:** after an IP change, the dispatcher or cron publishes the new IP. On its next pass the daemon sees DNS_IP ≠ NEW_IP and sends its first IP back. The concurrency agent reproduced this: passes 3 and 4 logged "from: 203.0.113.5 to: 198.51.100.1".

**Fix:** `unset NEW_IP DNS_IP` at the start of each pass, or run each pass in a subshell.

### H5 — Failures are hidden and the daemon stops

```sh
# functions:164-170
send_update
RC=$?
if [ $RC != 0 ]; then
	log "Error: Updating $FQDN failed (RC=$RC)."
```

`functions` sets `set -e`, so a failed `nsupdate` (server down, TSIG time skew, bad key) exits right after `send_update`.
- The error line never runs (lines 166-167 cannot be reached).
- The only log line is "Send update …".
- `ddns-update -d` stops for good at the first temporary failure. The `exit 1` calls at :147 and :157 do the same.
- The cron and dhclient samples send output to /dev/null, so nothing at all is recorded.

**Fix:** `if send_update; then log ok; else RC=$?; log "Error …"; fi`. Use `return` instead of `exit` in library functions, and in `-d` mode wrap each pass with `|| log …`.

### Medium findings

- **M1 [SAST SC2089/2090]:** with `NOPROXY="--noproxy '*'"`, curl gets the argument `'*'` with the quote characters in it. That matches no host, so `http_proxy` is still used (reproduced). **Fix:** `curl ${NOPROXY:+--noproxy '*'}`, or build the options with `set --`.
- **M2:** curl fails because the link is not up yet. `$EXTERNAL && A || B` then publishes `get_interface_ip` for an external name, or an empty value that nsupdate rejects. `-s` without `-f` accepts an HTML error page. **Fix:** use `if/else`, no implicit fallback, `curl -f`, and check the IP format.
- **M3:** `100.64.3.4` was published (reproduced). **Fix:** one check that rejects special-use ranges for each address family.
- **M4:** `[ $USE_IPV6 ]` is true for any non-empty string, so `false` gives `RRTYPE=AAAA`, and an IPv4 address goes into an AAAA record and fails. **Fix:** `[ "$USE_IPV6" = true ]`, and the same for `FORCE_TCP`.
- **M5:** `dig` has no record type, so it returns A. `[0-9.]*` cannot match IPv6, so `2001:db8::5/64` gives `2001`. **Fix:** pass `$RRTYPE` to dig and the fallbacks; parse `inet6` with `[^/ ]*` and filter `scope global`.
- **M6:** `functions` sources the default conf and runs `set_defaults` before `ddns-update` reads its arguments. **Fix:** read the arguments first, then source the conf and set defaults; check that the `-d` value is a number.
- **M7:** `logger -f FILE msg`: `-f` means "read messages from FILE". If the file is missing, it returns 1 (confirmed), and `set -e` stops before nsupdate. If the file exists, logger says "file is ignored". With `USE_LOGGER=false`, the `ddns-update` user cannot write a root-created file. **Fix:** drop `-f`; append with `>>` when `LOGFILE` is set; package the file as `%ghost %attr(0640,…)`, not `%dir`.
- **M8:** `IF` falls back to `eth0`, so `[ "$1" == "$IF" ]` is false for `enp3s0` and nothing is logged. The hook also sources `functions` (which runs `find_primary_dns`) on every dispatcher event for every interface, before filtering. **Fix:** check `$1/$2` before sourcing; when `IF` is empty, accept any interface or log a warning; add timeouts.
- **M9:** the dispatcher (root), the dbus daemon (user), cron and `-d` each look up the IP and send delete+add without a `prereq`. A run that read the IP before the route change can send last. **Fix:** `flock` on a lock file in `/run/ddns-update` that both users can use; optionally add `prereq`.
- **M10:** `path_namespace=…/IP4Config` matches docker0, veth* and VPNs, and `--profile` adds one extra run at startup. 1 header + 8 signals gave 9 runs (reproduced). A local user can send fake signals (`dbus-send --system --type=signal …`). **Fix:** add a `sender='org.freedesktop.NetworkManager'` match; drain waiting events with `read -t` and do one run.
- **M11:** with no `dbus-monitor` (dbus-tools not required), the pipeline exits 0 and stderr goes to /dev/null. A system-bus restart ends the loop. No `Restart=`. **Fix:** add `Requires: dbus-tools curl iproute`, `Restart=always` with `RestartSec=`, and keep stderr.
- **M12:** README step 2 links `/usr/bin/ddns-update` as the dispatcher, which fails on the dispatcher's arguments, and `functions` is never installed. **Fix:** document installing `functions` to `/usr/libexec/ddns-update/` and `50-ddns-update` as the hook.

### Low findings

- **L1:** after a key rollover, two `K<zone>.+165+*.private` files make `[ -f $KEY ]` fail with "binary operator expected", and the log says the key is missing. **Fix:** resolve the glob once and fail clearly when 0 or more than 1 file matches; quote `"$KEY"`.
- **L2:** `cut -d. -f2-` prints a line with no dot unchanged. **Fix:** `cut -s`, and fail when ZONE is empty.
- **L3:** compare strings (`[ "$X" = true ]`) instead of running the value as a command.
- **L4 [SAST SC3046/SC3014]:** use `.` and `=`.
- **L5:** remove `PIDFile=` from the unit (Type=simple; the daemon never writes it, and systemd deletes the PIDFile of a separate `ddns-update -d` on stop); add `trap 'rm -f …' EXIT` in `-d` mode; do not write as root into a directory the user owns.
- **L6:** use `SERVER` from the config when a key is used; make the web fallback optional.
- **L7:** `daemon` runs `ddns-dbus-daemon` in the foreground (it never forks); there is no pidfile; `start` exits 0 when `/var/lock/subsys/network` is missing. **Fix:** run it in the background and write `$!`, or drop EL6 support.
- **L8:**
  - `License: GPL-3.0-or-later` (or whatever the author intends).
  - `Source0: …/archive/%{version}/%{name}-%{version}.tar.gz`.
  - Delete the `mkdir …/%{name}/lfarkas` line.
  - Own `%{_libexecdir}/%{name}`.
  - Remove `%clean`, `BuildRoot` and `Group`.
  - Update `%changelog`.
- **L9:** `Wants=/After=network-online.target`; `NoNewPrivileges=`, `ProtectSystem=strict`, `ProtectHome=`, `PrivateTmp=`.
- **L10:**
  - Commit or remove the Dockerfile reference.
  - Fix the "sample" paths and the cron frequency text.
  - Add `chgrp ddns-update` / `chmod 640` to the key comment in `ddns-update.conf`.
- **L11:** run the tests under `env -i`; make the dig stub check its arguments; add cases for H1, H5, M3, M4 and L1; add a `make test` or `%check` target.

## shellcheck hints checked and not reported

- SC2328 / SC2327 / SC2092 (functions:90, 92, 104, 107, backticks around `command -v … >/dev/null` in `if`): this works, because an empty command takes the exit status of its substitution, and `tests/dig-comments.sh` exercises it. Style only.
- SC2034 on every `ddns-update.conf` variable: false positives, because the file is sourced.
- SC2086 (44 info) and SC2006 (18 style): unquoted expansions and backticks. The real effects are covered by H1, M1 and L1.
