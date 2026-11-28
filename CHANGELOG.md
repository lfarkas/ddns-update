# Changelog

## 1.6

**Date**: 2026-11-28
**Commits**: 13 commits since 1.5
**Files changed**: 22

### Highlights

- Fixes all 28 findings of the 2026-11-28 code audit, among them: the discovered address is checked before it goes into the signed DNS update, the IP lookup uses HTTPS, root owns the config, and special-use addresses are not published.
- The NetworkManager hook, the D-Bus service and the SysV init script work as described (one run at a time, restart on failure, start/stop), and the scripts run under a POSIX /bin/sh (dash).
- An automated test suite (`make test`, `%check` in the spec).

### Security Fixes

- **Validate the discovered address before the DNS update; HTTPS lookups** — a malformed lookup answer could add records to the signed update; the default IP lookup now uses HTTPS; failures are logged and the `-d` daemon keeps running (audit H1, H2, H4, H5) (70eb8b4)
- **Root owns the config directory and files** — the service user could change files that root sources; upgrades fix the owner of existing files (audit H3) (b8dd0a6)
- **Hardening and the remaining audit fixes** — the D-Bus service reacts only to NetworkManager's signals, once per burst, restarts on failure and is hardened; runs take a run lock that other users cannot take; no pidfile is written into the service user's directory; plus the fixes under Bug Fixes (audit M1, M5–M12, L1–L11) (ae7e298)

### Bug Fixes

- **Part of ae7e298** — `-c FILE` is honoured, `-d` checks its interval, booleans are compared instead of run, IPv6 lookups and interface addresses work, `--noproxy` is passed correctly, `LOGFILE` is written directly, the NetworkManager hook works with modern interface names and DHCPv6, several key files or a host name without a domain give clear errors, the SysV init script starts and stops the daemon, and the spec is cleaned up (listed once, under Security Fixes)
- **Do not publish special-use addresses; fix `false` booleans** — CGNAT, loopback, link-local, multicast, reserved and IPv6 ULA addresses are refused; `USE_IPV6=false` and `FORCE_TCP=false` no longer turn the option on (audit M3, M4) (2009642)
- **Refuse special-use addresses in any spelling** — IPv6 is compared in a normalized form; malformed addresses are refused (982eefb)
- **Ignore dig comment lines** — timeout lines no longer end up in SERVER or the current address (52e3926)

### New Features

- **Prefer a tsig-keygen key file** — `<zone>.key` is used before the deprecated `K*.private` pair; the README shows how to convert (4eb875e)

### Documentation

- **Code review report 2026-11-28** (582707f)
- **Report status updates for PRs #6, #7, #8 and #10** (aeec752, 278afe5, a4f9021, 16460fc)

### Infrastructure

- **Renovate configuration** (6ca1f2e)

### Breaking Changes

Checked: config keys and defaults, CLI options, file paths, package dependencies and the unit file.

- `/etc/ddns-update` and its files are now `root:ddns-update` (directory 0750, files 0640).
- Boolean settings: only `true`/`false` count; other values keep the default (e.g. `EXTERNAL=no` now means external).
- The NetworkManager hook: an empty `IF` now means any interface (it was `eth0` only).
- The api.hackertarget.com DNS fallback is off unless `WEB_DNS_LOOKUP=true`.
- Special-use addresses are refused unless `ALLOW_PRIVATE=true`.
- `ddns-update -d` with a non-positive-number value, a zero or non-numeric `INTERVAL` in daemon mode, and `-c` with a missing or empty file are errors.
- `ddns-update -d` no longer writes `/run/ddns-update/ddns-update.pid`; the unit has no `PIDFile=`; the SysV pidfile is `/var/run/ddns-dbus-daemon.pid`.
- The systemd service uses `ProtectSystem=strict`: a `LOGFILE` other than `/var/log/ddns-update.log` needs `ReadWritePaths=`.
- New package dependencies: curl, iproute, util-linux, dbus-tools (dbus on EL7 and older).

**Full Changelog**: 1.5...1.6
