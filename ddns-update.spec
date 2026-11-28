# Older rpm (EL6) does not define the _rundir macro.
%{!?_rundir:%global _rundir %{_localstatedir}/run}

Summary:           Client to update dynamic DNS host entries
Name:              ddns-update
Version:           1.5
Release:           1%{?dist}
License:           GPLv2+
%if 0%{?rhel} && 0%{?rhel} <= 6
Group:             System Environment/Daemons
%endif
URL:               https://github.com/lfarkas/%{name}
Source0:           https://github.com/lfarkas/%{name}/archive/%{version}/%{name}-%{version}.tar.gz

BuildArch:         noarch
# %check: flock (run lock) and setsid (init script test).
BuildRequires:     util-linux

Requires(pre):     shadow-utils
Requires:          bind-utils
# curl: the default CMD; iproute: interface addresses; util-linux: flock.
Requires:          curl iproute util-linux
%if 0%{?fedora} >= 27 || 0%{?rhel} >= 8
Requires:          dbus-tools
%else
Requires:          dbus
%endif
%if 0%{?fedora} > 14 || 0%{?rhel} > 6
BuildRequires:     systemd
Requires(post):    systemd
Requires(preun):   systemd
Requires(postun):  systemd
%else
Requires(post):    /sbin/chkconfig
Requires(preun):   /sbin/service, /sbin/chkconfig
Requires(postun):  /sbin/service
%endif

%description
ddns-update is a shell client used to update dynamic DNS entries with nsupdate
Features include: Operating as a daemon, manual and automatic updates, static 
and dynamic updates, optimized updates and sending update status to syslog or logfile.

%prep
%setup -q

%build

%check
# tests/packaging.sh builds this package itself; run the others.
for t in tests/*.sh; do
	[ "$t" = tests/packaging.sh ] || sh "$t" || exit 1
done

%install
install -D -p -m 755 ddns-update $RPM_BUILD_ROOT%{_bindir}/ddns-update
install -D -p -m 755 ddns-dbus-daemon $RPM_BUILD_ROOT%{_bindir}/ddns-dbus-daemon
install -D -p -m 755 functions $RPM_BUILD_ROOT%{_libexecdir}/%{name}/functions
install -D -p -m 755 50-%{name} $RPM_BUILD_ROOT%{_sysconfdir}/NetworkManager/dispatcher.d/50-%{name}
install -D -p -m 600 ddns-update.conf $RPM_BUILD_ROOT%{_sysconfdir}/%{name}/ddns-update.conf
%if 0%{?fedora} > 14 || 0%{?rhel} > 6
install -D -p -m 644 %{name}.service $RPM_BUILD_ROOT%{_unitdir}/%{name}.service
install -D -p -m 644 tmpfiles-ddns-update.conf $RPM_BUILD_ROOT%{_tmpfilesdir}/%{name}.conf
%else
install -D -p -m 755 %{name}.initscript $RPM_BUILD_ROOT%{_sysconfdir}/rc.d/init.d/%{name}
%endif
mkdir -p $RPM_BUILD_ROOT%{_rundir}/%{name}
# The log file is a ghost, created at install; older rpm needs it here.
install -D -p -m 640 /dev/null $RPM_BUILD_ROOT%{_localstatedir}/log/%{name}.log


%pre
getent group %{name} > /dev/null || %{_sbindir}/groupadd -r %{name}
getent passwd %{name} > /dev/null || %{_sbindir}/useradd -r -g %{name} -d / -s /sbin/nologin -c "Dynamic DNS Updater" %{name}
exit 0

%post
# An upgrade keeps an edited ddns-update.conf (noreplace) and the key files
# with their old owner, the ddns-update user. Give them to root, as on a new
# install (audit H3).
for f in %{_sysconfdir}/%{name}/*; do
	[ -f "$f" ] && [ ! -L "$f" ] && [ "$(stat -c %U "$f")" = %{name} ] || continue
	chown root:%{name} "$f" && chmod 640 "$f" ||
		echo "warning: could not make $f root:%{name} 0640; fix it by hand" >&2
done
# The log file is %ghost (not in the package): create it, so the service
# user can write it when LOGFILE names it.
[ -e %{_localstatedir}/log/%{name}.log ] ||
	install -m 640 -o %{name} -g %{name} /dev/null %{_localstatedir}/log/%{name}.log || :
%if 0%{?fedora} > 14 || 0%{?rhel} > 6
%if 0%{?fedora} >= 18
	%systemd_post %{name}.service
%else
if [ $1 -eq 1 ]; then 
	# Package install, not upgrade
	/bin/systemctl daemon-reload > /dev/null 2>&1 || :
fi
%endif
%else
	/sbin/chkconfig --add %{name}
%endif

%preun
%if 0%{?fedora} > 14 || 0%{?rhel} > 6
%if 0%{?fedora} >= 18
	%systemd_preun %{name}.service
%else
# Work around RHBZ #655116
if [ $1 -eq 0 ]; then
	# Package removal, not upgrade
	/bin/systemctl --no-reload disable %{name}.service > /dev/null 2>&1 || :
	/bin/systemctl stop %{name}.service > /dev/null 2>&1 || :
fi
%endif
%else
if [ $1 -eq 0 ]; then
	/sbin/service %{name} stop > /dev/null 2>&1 || :
	/sbin/chkconfig --del %{name}
fi
%endif


%postun
%if 0%{?fedora} > 14 || 0%{?rhel} > 6
%if 0%{?fedora} >= 18
	%systemd_postun_with_restart %{name}.service
%else
/bin/systemctl daemon-reload >/dev/null 2>&1 || :
if [ $1 -ge 1 ]; then
	# Package upgrade, not uninstall
	/bin/systemctl try-restart %{name}.service >/dev/null 2>&1 || :
fi
%endif
%else
if [ $1 -ne 0 ]; then
	/sbin/service %{name} condrestart > /dev/null 2>&1 || :
fi
%endif


%files
%defattr(-,root,root,-)
%if 0%{?fedora} > 14 || 0%{?rhel} > 6
%license LICENSE
%else
%doc LICENSE
%endif
%doc README* sample/*

%if 0%{?fedora} > 14 || 0%{?rhel} > 6
%{_unitdir}/%{name}.service
%{_tmpfilesdir}/%{name}.conf
%else
%{_sysconfdir}/rc.d/init.d/%{name}
%endif
%if 0%{?fedora}%{?rhel} > 4
%{_sysconfdir}/NetworkManager/dispatcher.d/50-%{name}
%endif

%attr(750,root,%{name}) %dir %{_sysconfdir}/%{name}
%attr(640,root,%{name}) %config(noreplace) %{_sysconfdir}/%{name}/%{name}.conf
%{_bindir}/*
%dir %{_libexecdir}/%{name}
%{_libexecdir}/%{name}/functions
# 0750: any user who can open the directory can flock it (the run lock)
# and so block every update.
%attr(0750,%{name},%{name}) %dir %{_rundir}/%{name}/
%ghost %attr(0640,%{name},%{name}) %{_localstatedir}/log/%{name}.log


%changelog
* Sat Nov 28 2026 Levente Farkas <lfarkas@lfarkas.org> - 1.5-1
- Fix the audit findings of 2026-11-28: input checks, HTTPS lookups,
  root-owned config, IPv6, logging, NetworkManager hook, run lock,
  D-Bus service restart and hardening, SysV init script
* Sat Oct 29 2016 Levente Farkas <lfarkas@lfarkas.org>
- initial release
